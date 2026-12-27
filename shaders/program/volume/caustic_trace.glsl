#include "/lib/water/caustic.glsl"
#include "/lib/water/wave_strength.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(32, 32, 1);
// Four equal incident packets per texel in the 16 m FFT band.
// Deposit the full footprint, including folds and overlaps. Assign the
// fixed-point rounding residual to the last two taps of each row.
void deposit(vec2 texel_position, int layer) {
    ivec2 base_texel = ivec2(floor(texel_position));
    vec2 texel_fraction = fract(texel_position);
    uint bottom = uint(round(texel_fraction.y * FOCUS_SCALE));
    uvec2 total = uvec2(uint(FOCUS_SCALE) - bottom, bottom);
    uvec2 right = uvec2(round(texel_fraction.x * vec2(total)));
    for (int corner_index = 0; corner_index < 2; corner_index++) {
        atomicAdd(packets[focusIndex(ivec3(base_texel + ivec2(0, corner_index), layer))],
                  total[corner_index] - right[corner_index]);
        atomicAdd(packets[focusIndex(ivec3(base_texel + ivec2(1, corner_index), layer))], right[corner_index]);
    }
}

void main() {
    vec2 uv = (vec2(gl_GlobalInvocationID.xy) + 0.5) / 256.0;
    vec2 slope = textureLod(chopTex, uv, 0.0).zw;
    vec3 light = keyDir();
    vec2 delta = deflection(slope * FOCUS_WIND, light, refracted_sun_direction(light));
    vec2 offset = delta * (FOCUS_DEPTH * 8.0);
    for (int layer = 0; layer < 8; layer++)
        deposit(uv * 128.0 - 0.5 + offset * float(layer + 1), layer);
}
