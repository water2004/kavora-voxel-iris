#include "/lib/water/caustic.glsl"
#include "/lib/water/wave_strength.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(32, 32, 1);

// Split each packet between two rows first. The left tap receives the
// remainder after rounding the right, so each row conserves its energy.
void deposit_caustic_packet(vec2 texel_position, int layer) {
    ivec2 base_texel = ivec2(floor(texel_position));
    vec2 fraction = fract(texel_position);
    uint bottom_energy = uint(round(fraction.y * packet_energy));
    uvec2 row_energy = uvec2(uint(packet_energy) - bottom_energy, bottom_energy);
    uvec2 right_energy = uvec2(round(fraction.x * vec2(row_energy)));
    for (int row = 0; row < 2; row++) {
        ivec3 left = ivec3(base_texel + ivec2(0, row), layer);
        ivec3 right = ivec3(base_texel + ivec2(1, row), layer);
        atomicAdd(caustic_data[caustic_index(left)], row_energy[row] - right_energy[row]);
        atomicAdd(caustic_data[caustic_index(right)], right_energy[row]);
    }
}

void main() {
    vec2 uv = (vec2(gl_GlobalInvocationID.xy) + 0.5) / float(caustic_ray_resolution);
    vec2 slope = textureLod(chopTex, uv, 0.0).zw;
    vec3 to_light = keyDir();
    vec3 to_surface = refracted_sun_direction(to_light);
    vec2 deflection = caustic_deflection(slope * caustic_reference_wind, to_light, to_surface);
    vec2 texels_per_layer = deflection * (caustic_layer_spacing * caustic_texels_per_block);
    for (int layer = 0; layer < caustic_layers; layer++)
        deposit_caustic_packet(uv * float(caustic_resolution) - 0.5 + texels_per_layer * float(layer + 1), layer);
}
