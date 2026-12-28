#[vertex]
#version 450 core

layout(location = 0) in vec3 vertex_attrib;

void main()
{
    gl_Position = vec4(vertex_attrib, 1.0);
}

#[fragment]
#version 450 core

// Constants to make dealing with flags easier
const uint F_FILL_EDGE = 1u; // fill seed pixels in msaa + post-opaque
const uint F_XRAY = 2u;
const uint F_INNER_RING = 4u;
const uint F_MSAA_SHIFT = 8u;
const uint F_SMOOTH = 16u;

// Results from jump flood:
// nearest seed's coordinates packed as (x + 1) | ((y + 1) << 16), 0 = none reached
layout(set = 0, binding = 0) uniform usampler2D u_flood;
// Resolved depth (after msaa)
layout (set = 0, binding = 1) uniform sampler2D u_depth;

// Outline parameters
layout(push_constant, std430) uniform Params {
    vec4 color;
    vec4 secondary_color;
    float width;
    float glow;
    float z_shift;
    uint flags;
} params;

// Output
layout(location = 0) out vec4 frag_color;

// Gets coordinates from uint value
ivec2 unpack_seed(uint v) {
    return ivec2(int(v & 0xFFFFu), int(v >> 16)) - 1;
}

// Pixel-perfect coverage of the outer edge
float hard_outline_coverage(float dist_sq, float msaa_shift) {
    float r = params.width + msaa_shift - 0.5;
    return dist_sq <= r * r ? 1.0 : 0.0;
}

// Finds the outer edge and a starting point for a gradient near the inner edge.
// Used for glow and color gradient.
vec2 find_gradient_points(float ratio, float msaa_shift) {
    float outer_edge = params.width + msaa_shift - 0.5;
    float inner_edge = min(outer_edge - 1.0, params.width * (1.0 - ratio));
    return vec2(inner_edge, outer_edge);
}

// Smoothened outer edge
// Glow 0 gives a 1-pixel AA ramp, glow 1 fades across the whole width
float soft_outline_coverage(float dist_sq, float ratio, float msaa_shift) {
    vec2 edges = find_gradient_points(ratio, msaa_shift);
    //return 1.0 - smoothstep(edges.x, edges.y, sqrt(dist_sq));
    // exponential tail option
    float x = clamp((sqrt(dist_sq) - edges.x) / (edges.y - edges.x), 0.0, 1.0);
    float sharpness = 4.0;
    return (exp2(-sharpness * x) - exp2(-sharpness)) / (1.0 - exp2(-sharpness));
}

// Filling the gradient between 2 colors
vec4 calculate_color_gradient(float dist_sq, float ratio, float msaa_shift) {
    vec2 edges = find_gradient_points(ratio, msaa_shift);
    return vec4(1.0 - smoothstep(edges.x, edges.y, sqrt(dist_sq)));
}

// For pixels at the edge of the mask
float edge_seed_coverage(ivec2 c, bool xray, bool smoothen) {
    float own_depth = xray ? 0.0 : texelFetch(u_depth, c, 0).r;
    float count = 0.0;
    // Sample neighbors to figure out if we're on edge
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            ivec2 nc = c + ivec2(x, y);
            uint n = texelFetch(u_flood, nc, 0).r;
            // outside of the mask: no seed reached it, or its nearest seed is another pixel
            bool outside = n == 0u || unpack_seed(n) != nc;
            if (outside && (xray || texelFetch(u_depth, nc, 0).r <= own_depth)) { count += 1.0; }
        }
    }
    // Count instead of binary return slightly smoothens the inner ring without needing jf data
    float coverage = clamp(count / 3.0, 0.0, 1.0);
    return smoothen ? coverage : ceil(coverage);
}

// Read the jump-flood results and draw the outline where they point to
void main() {
    gl_FragDepth = gl_FragCoord.z; // depth writes have to happen in all branches
    ivec2 coord = ivec2(gl_FragCoord.xy);

    uint packed_seed = texelFetch(u_flood, coord, 0).r;
    if (packed_seed == 0u) { discard; } // no seed reached this pixel
    ivec2 seed = unpack_seed(packed_seed);
    vec2 seed_delta = vec2(coord - seed);
    float dist_sq = dot(seed_delta, seed_delta); // squared distance to the nearest seed, 0 = self

    bool fill_edge = (params.flags & F_FILL_EDGE) != 0u;
    bool smoothen = (params.flags & F_SMOOTH) != 0u;
    bool xray = (params.flags & F_XRAY) != 0u;
    bool inner_ring = (params.flags & F_INNER_RING) != 0u;
    float msaa_shift = (params.flags & F_MSAA_SHIFT) != 0u ? 0.5 : 1.0; // with MSAA on, seed is .5 pixels further

    float coverage;
    // We put the outline ever so slightly in front of the object itself
    // This prevents z-fighting with the ground and other neighboring planes
    // Reverse-Z depth is roughly 1 / distance, 1.001 is about 0.1% of the distance (1cm at 10m, 10 cm at 100 m)
    // Maybe for consistency + z_shift would be better than * depth_bias, worth testing both
    float depth_bias = 1.0 + params.z_shift;

    if (dist_sq > 0.0) { // this pixel belongs to the outline
        coverage = smoothen ? soft_outline_coverage(dist_sq, params.glow, msaa_shift) : hard_outline_coverage(dist_sq, msaa_shift);
        if (coverage <= 0.0) {discard; }
        // Check for objects in front to prevent spill
        float srcDepth = xray ? 1.0 : texelFetch(u_depth, seed, 0).r * depth_bias;
        if (fill_edge) {
            gl_FragDepth = srcDepth; // hardware depth test in msaa + post-opaque
        } else if (!xray && texelFetch(u_depth, coord, 0).r > srcDepth) {
            discard; // manual depth test
        }
    } else { // this is a seed pixel inside of the mask
        if (fill_edge) { // MSAA + post-opaque
            // stencil test keeps only samples outside of the object, so inner ring can't appear;
            // hardware depth test handles occlusion
            gl_FragDepth = xray ? 1.0 : texelFetch(u_depth, seed, 0).r * depth_bias;
            coverage = 1.0;
        } else if (inner_ring) {
            // "Inner ring" overrides tests & spills glow inside of the mask
            // (the only viable edge smoothing option for msaa + post-transparency,
            // or a stylistic choice for non-msaa)
            coverage = edge_seed_coverage(coord, xray, smoothen);
            if (coverage <= 0.0) {discard;}
        } else { // let stencil test handle the inner edge
            discard;
        }
    }
    vec4 color = mix(params.secondary_color, params.color, calculate_color_gradient(dist_sq, 1.0, msaa_shift));
    frag_color = vec4(color.rgb, color.a * coverage);
}
