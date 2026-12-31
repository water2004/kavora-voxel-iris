#include "/lib/volume/noise_volume.glsl"
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(24, 24, 24);
#include "/lib/core/periodic_lattice.glsl"

float swirl(vec3 noise_position, int count, uint salt) {
    vec3 grid_position = noise_position * float(count);
    ivec3 cell = ivec3(floor(grid_position));
    vec3 cell_fraction = fract(grid_position);
    vec3 axis_weights =
        cell_fraction * cell_fraction * cell_fraction * (10.0 + cell_fraction * (6.0 * cell_fraction - 15.0));
    float sum = 0.0;
    for (int corner_index = 0; corner_index < 8; ++corner_index) {
        ivec3 cell_offset = ivec3(corner_index, corner_index >> 1, corner_index >> 2) & 1;
        vec3 weight = mix(1.0 - axis_weights, axis_weights, vec3(cell_offset));
        vec3 gradient = lattice_random_vector(lattice_seed(cell + cell_offset, count, salt)) - 0.5;
        sum += dot(gradient, cell_fraction - vec3(cell_offset)) * weight.x * weight.y * weight.z;
    }
    return sum;
}

// Soft union of cell centres on a distorted periodic lattice. Keep independent
// bands so a ray can discard frequencies below its projected resolution.
float billows(vec3 noise_position, int count, uint salt) {
    vec3 grid_position = noise_position * float(count);
    ivec3 cell = ivec3(floor(grid_position));
    vec3 cell_fraction = fract(grid_position);
    float nearest_distance_squared = 4.0;
    for (int offset_x = -1; offset_x <= 1; ++offset_x)
        for (int offset_y = -1; offset_y <= 1; ++offset_y)
            for (int offset_z = -1; offset_z <= 1; ++offset_z) {
                ivec3 cell_offset = ivec3(offset_x, offset_y, offset_z);
                vec3 center = 0.05 + 0.90 * lattice_random_vector(lattice_seed(cell + cell_offset, count, salt));
                vec3 delta = cell_fraction - vec3(cell_offset) - center;
                float distance_squared = dot(delta, delta);
                float overlap = max(0.10 - abs(nearest_distance_squared - distance_squared), 0.0);
                nearest_distance_squared =
                    min(nearest_distance_squared, distance_squared) - 2.5 * overlap * overlap;
            }
    return clamp(1.0 - sqrt(max(0.0, nearest_distance_squared)), 0.0, 1.0);
}

void main() {
    ivec3 output_cell = ivec3(gl_GlobalInvocationID);
    ivec3 volume_size = ivec3(noise_volume_size);
    if (any(greaterThanEqual(output_cell, volume_size))) return;
    vec3 volume_uv = (vec3(output_cell) + 0.5) / vec3(volume_size);
    vec3 warp = vec3(swirl(volume_uv, 4, 371u), swirl(volume_uv, 5, 504u), swirl(volume_uv, 4, 791u));
    vec3 warped_uv = volume_uv + 0.089 * warp;
    vec4 field = vec4(billows(warped_uv, 4, 521u), billows(warped_uv, 8, 1932u), billows(warped_uv, 16, 827u),
                      billows(warped_uv, 32, 672u));
    noise_volume[noise_voxel_index(output_cell)] = pack_half4(field);
}
