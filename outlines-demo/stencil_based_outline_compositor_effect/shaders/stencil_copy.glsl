#[vertex]
#version 450 core
layout(location = 0) in vec3 vertex_attrib;

void main()
{
    gl_Position = vec4(vertex_attrib, 1.0);
}

// Copies results of the stencil test onto a texture that will serve as the jf mask/seed

#[fragment]
#version 450 core
// Pixels that fail stencil test are already discarded by running tests before fragment
layout(early_fragment_tests) in;
// One packed uint per seed: (x + 1) | ((y + 1) << 16). The texture is cleared to 0 = "no seed"
layout(r32ui, set = 0, binding = 0) uniform restrict writeonly uimage2D u_seed;

void main() {
    // fragCoord sits at pixel center, so its int matches GlobalInvocationID
    ivec2 pos = ivec2(gl_FragCoord.xy);
    imageStore(u_seed, pos, uvec4(uint(pos.x + 1) | (uint(pos.y + 1) << 16), 0u, 0u, 0u));
}
