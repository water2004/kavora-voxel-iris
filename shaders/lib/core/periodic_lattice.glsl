#include "/lib/core/procedural_seed.glsl"
// Periodic integer lattice, used only during procedural field generation.
uint lattice_seed(ivec3 cell, int count, uint salt) {
    ivec3 wrapped = (cell + count) % count;
    uvec3 wrapped_cell = uvec3(wrapped);
    uint hash_bits =
        wrapped_cell.x * 0x8da6b343u ^ wrapped_cell.y * 0xd8163841u ^ wrapped_cell.z * 0xcb1ab31fu ^ salt;
    return mix_seed(hash_bits);
}

vec3 lattice_random_vector(uint hash_bits) {
    return vec3(uvec3(hash_bits, hash_bits >> 10, hash_bits >> 20) & 1023u) * (1.0 / 1024.0) + 0.5 / 1024.0;
}
