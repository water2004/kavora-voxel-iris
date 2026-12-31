#ifndef LATTICE_NOISE_GLSL
#define LATTICE_NOISE_GLSL

// Four lattice corners at once. Keep world XZ and wind periodic over 65536 m.
vec4 noise_corner_values(ivec3 cell, int period) {
    uvec4 column_x = uvec4(cell.x + ivec4(0, 1, 0, 1)) & uint(period - 1);
    uvec4 column_z = uvec4(cell.z + ivec4(0, 0, 1, 1)) & uint(period - 1);
    uvec4 hash_bits = column_x * 0x73b48d13u ^ column_z * 0x8da6b343u ^ uint(cell.y) * 0xd8163841u;
    hash_bits = (hash_bits ^ (hash_bits >> 16)) * 0x7feb352du;
    return vec4(hash_bits ^ (hash_bits >> 13)) * (1.0 / 4294967296.0);
}

float lattice_value_noise(vec3 noise_position, int period, bool volume) {
    ivec3 base_cell = ivec3(floor(noise_position));
    vec3 cell_fraction = fract(noise_position);
    cell_fraction = cell_fraction * cell_fraction * (3.0 - 2.0 * cell_fraction);
    vec4 corner_hashes = noise_corner_values(base_cell, period);
    if (volume) corner_hashes = mix(corner_hashes, noise_corner_values(base_cell + ivec3(0, 1, 0), period), cell_fraction.y);
    vec2 columns = mix(corner_hashes.xz, corner_hashes.yw, cell_fraction.x);
    return mix(columns.x, columns.y, cell_fraction.z);
}

#endif
