#[compute]
#version 450

// Runs a jump flood algorithm over a rectangle region of the screen.
// Each pixel stores the coordinates of its nearest seed, packed into a single uint:
// (x + 1) | ((y + 1) << 16), with 0 meaning "no seed found yet".
// Distances aren't stored, the Draw Outline pass recalculates them from the coordinates.

// Invocations in the (x, y, z) dimension.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

// Our textures.
layout(r32ui, set = 0, binding = 0) uniform restrict readonly uimage2D u_src_image;
layout(r32ui, set = 0, binding = 1) uniform restrict writeonly uimage2D u_dest_image;

// Parameters that set our limits
layout(push_constant, std430) uniform Params {
    ivec4 rect; // region to process: min.xy and max.xy, both inclusive
    uint stride; // distance around UV to sample
} params;

// Returns coordinates stored in a uint
ivec2 unpack_seed(uint v) {
    return ivec2(int(v & 0xFFFFu), int(v >> 16)) - 1;
}

// perform a single pass of jump flood from image_0 to image_1
void main() {
    ivec2 pos = params.rect.xy + ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThan(pos, params.rect.zw))) { return; }

    int stride = int(params.stride);
    int best_dist = 0x7FFFFFFF; // flood's reach stays far below this
    uint best_seed = 0u;

    for (int x = -1; x <= 1; x++) {
        for (int y = -1; y <= 1; y++) {
            // Reads are clamped to the region: outside of it the
            // ping-pong texture can still hold stale data from earlier frames
            ivec2 offset = ivec2(x * stride, y * stride);
            ivec2 offset_pos = clamp(
                    pos + offset, params.rect.xy, params.rect.zw);
            uint candidate = imageLoad(u_src_image, offset_pos).r;
            if (candidate == 0u) { continue; }
            ivec2 pos_delta = pos - unpack_seed(candidate);
            int dist = pos_delta.x * pos_delta.x + pos_delta.y * pos_delta.y;
            if (dist < best_dist) {
                best_dist = dist;
                best_seed = candidate;
            }
        }
    }

    imageStore(
        u_dest_image,
        pos,
        uvec4(best_seed, 0u, 0u, 0u));
}
