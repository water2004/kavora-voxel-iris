// Periodic integer lattice, used only during procedural field generation.
uint lattice(ivec3 cell, int count, uint salt) {
    ivec3 wrapped = (cell + count) % count;
    uvec3 wrapped_cell = uvec3(wrapped);
    uint hash_bits =
        wrapped_cell.x * 0x8da6b343u ^ wrapped_cell.y * 0xd8163841u ^ wrapped_cell.z * 0xcb1ab31fu ^ salt;
    hash_bits = (hash_bits ^ (hash_bits >> 16)) * 0x7feb352du;
    hash_bits = (hash_bits ^ (hash_bits >> 15)) * 0x846ca68bu;
    return hash_bits ^ (hash_bits >> 16);
}

vec3 randomVector(uint hash_bits) {
    return vec3(uvec3(hash_bits, hash_bits >> 10, hash_bits >> 20) & 1023u) * (1.0 / 1024.0) + 0.5 / 1024.0;
}
