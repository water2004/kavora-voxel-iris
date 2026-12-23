#ifndef RAIN_RIPPLE_GLSL
#define RAIN_RIPPLE_GLSL

#include "/lib/sky/rain_field.glsl"

vec2 signedPair(uint code) {
    int packed_x = bitfieldExtract(int(code), 0, 16);
    int packed_z = int(code - uint(packed_x)) >> 16;
    return vec2(packed_x, packed_z);
}

vec2 bilinearSlope(ivec2 base_texel, vec2 texel_fraction, out vec2 dx, out vec2 dz) {
    vec2 lower_left = signedPair(slopes[slopeIndex(base_texel)]);
    vec2 lower_right = signedPair(slopes[slopeIndex(base_texel + ivec2(1, 0))]);
    vec2 upper_left = signedPair(slopes[slopeIndex(base_texel + ivec2(0, 1))]);
    vec2 upper_right = signedPair(slopes[slopeIndex(base_texel + ivec2(1))]);
    dx = mix(lower_right - lower_left, upper_right - upper_left, texel_fraction.y) * 32.0;
    dz = mix(upper_left - lower_left, upper_right - lower_right, texel_fraction.x) * 32.0;
    return mix(mix(lower_left, lower_right, texel_fraction.x), mix(upper_left, upper_right, texel_fraction.x),
               texel_fraction.y);
}

// Same differential layout as the continuous wind-wave bands. Never
// mix two stacked surfaces that share a column but have different roofs.
mat3 rainPatch(vec3 sample_position, float footprint, bool motion) {
    if (!is_overworld || rainStrength <= 0.0 || KV_RIPPLES <= 0.0 || footprint >= 0.12) return mat3(0.0);
    vec2 xz = sample_position.xz - floor(eyePoint().xz);
    float horizontal_distance = length(xz);
    if (horizontal_distance >= 7.8) return mat3(0.0);
    ivec2 column = precipitationAt(ivec2(floor(sample_position.xz)));
    int top = column.x;
    if (column.y != 1 || abs(sample_position.y - float(top)) > 0.75) return mat3(0.0);
    float weight = (1.0 - smoothstep(6.0, 7.8, horizontal_distance)) * (1.0 - smoothstep(0.025, 0.12, footprint));
    vec2 pos = xz * 32.0 + 255.5;
    ivec2 base_texel = ivec2(floor(pos));
    vec2 dx, dz;
    vec2 slope = bilinearSlope(base_texel, fract(pos), dx, dz);
    vec2 velocity = vec2(0.0);
    if (motion) {
        vec2 velocity_gradient_x, velocity_gradient_z;
        velocity =
            16.0 * bilinearSlope(base_texel + ivec2(0, 512), fract(pos), velocity_gradient_x, velocity_gradient_z);
    }
    return mat3(vec3(dx.x, velocity.x, dx.y), vec3(dz.x, velocity.y, dz.y), vec3(slope.x, 0.0, slope.y))
           * (KV_RIPPLES * weight / 16384.0);
}
#endif
