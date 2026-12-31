// The froxel and End sky passes sample the same four noise octaves.
// One half4 per texel in bufferObject.10. The resolution is not a power of two.
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
const int noise_volume_size = 96;
layout(std430, binding = KV_BIND_BODY_NOISE) buffer BodyNoise {
    uvec2 noise_volume[];
};
int noise_voxel_index(ivec3 base_cell) {
    return flatten(base_cell, ivec2(noise_volume_size));
}

vec4 sample_noise_volume(vec3 uv) {
    vec3 texel_position = fract(uv) * float(noise_volume_size) - 0.5;
    ivec3 base_cell = ivec3(floor(texel_position));
    vec3 cell_fraction = fract(texel_position);
    vec4 sum = vec4(0.0);
    for (int corner_index = 0; corner_index < 8; corner_index++) {
        ivec3 offset = (ivec3(corner_index) >> ivec3(0, 1, 2)) & 1;
        vec3 axis_weights = mix(1.0 - cell_fraction, cell_fraction, vec3(offset));
        ivec3 texel = (base_cell + offset + noise_volume_size) % noise_volume_size;
        vec4 sample_value = unpack_half4(noise_volume[noise_voxel_index(texel)]);
        sum += sample_value * (axis_weights.x * axis_weights.y * axis_weights.z);
    }
    return sum;
}
