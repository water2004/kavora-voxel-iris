// The periodic field occupies one SSBO. Preserve all four half floats.
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_BODY_NOISE) buffer BodyNoise {
    uvec2 samples3D[];
};
int bodyIndex(ivec3 base_cell) {
    return base_cell.x + 96 * (base_cell.y + 96 * base_cell.z);
}

vec4 cloudBody(vec3 uv) {
    vec3 texel_position = fract(uv) * 96.0 - 0.5;
    ivec3 base_cell = ivec3(floor(texel_position));
    vec3 cell_fraction = fract(texel_position);
    vec4 sum = vec4(0.0);
    for (int corner_index = 0; corner_index < 8; corner_index++) {
        ivec3 offset = (ivec3(corner_index) >> ivec3(0, 1, 2)) & 1;
        vec3 axis_weights = mix(1.0 - cell_fraction, cell_fraction, vec3(offset));
        uvec2 packed_sample = samples3D[bodyIndex((base_cell + offset + 96) % 96)];
        sum += vec4(unpackHalf2x16(packed_sample.x), unpackHalf2x16(packed_sample.y))
               * (axis_weights.x * axis_weights.y * axis_weights.z);
    }
    return sum;
}
