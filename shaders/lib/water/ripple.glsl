#ifndef RAIN_RIPPLE_GLSL
#define RAIN_RIPPLE_GLSL

#include "/lib/sky/rain_field.glsl"

vec2 signedPair(uint code) {
    int packed_x = bitfieldExtract(int(code), 0, 16);
    int packed_z = int(code - uint(packed_x)) >> 16;
    return vec2(packed_x, packed_z);
}

vec2 bilinearSlope(ivec2 base_texel, vec2 texel_fraction, out vec2 slope_gradient_x, out vec2 slope_gradient_z) {
    vec2 lower_left = signedPair(slopes[slopeIndex(base_texel)]);
    vec2 lower_right = signedPair(slopes[slopeIndex(base_texel + ivec2(1, 0))]);
    vec2 upper_left = signedPair(slopes[slopeIndex(base_texel + ivec2(0, 1))]);
    vec2 upper_right = signedPair(slopes[slopeIndex(base_texel + ivec2(1))]);
    slope_gradient_x = mix(lower_right - lower_left, upper_right - upper_left, texel_fraction.y) * RIPPLE_TEXELS_PER_BLOCK;
    slope_gradient_z = mix(upper_left - lower_left, upper_right - lower_right, texel_fraction.x) * RIPPLE_TEXELS_PER_BLOCK;
    return mix(mix(lower_left, lower_right, texel_fraction.x), mix(upper_left, upper_right, texel_fraction.x),
               texel_fraction.y);
}

// Same differential layout as the continuous wind-wave bands. Never
// mix two stacked surfaces that share a column but have different roofs.
mat3 rainPatch(vec3 sample_position, float footprint, bool motion) {
    if (!is_overworld || rainStrength <= 0.0 || KV_RIPPLES <= 0.0 || footprint >= 0.12) return mat3(0.0);
    // The grid snaps by whole blocks, while the viewing distance is continuous.
    float horizontal_distance = length(sample_position.xz - eye_in_grid().xz);
    if (horizontal_distance >= 7.45) return mat3(0.0);
    WeatherColumn column = precipitationAt(ivec2(floor(sample_position.xz)));
    int top = column.roof_height;
    if (column.kind != RAIN_COLUMN || abs(sample_position.y - float(top)) > 0.75) return mat3(0.0);
    float weight = (1.0 - smoothstep(5.8, 7.45, horizontal_distance)) * (1.0 - smoothstep(0.025, 0.12, footprint));
    vec2 ripple_texel = rain_texel_center(sample_position.xz, eye_in_grid().xz) - 0.5;
    ivec2 base_texel = ivec2(floor(ripple_texel));
    vec2 slope_gradient_x, slope_gradient_z;
    vec2 slope = bilinearSlope(base_texel, fract(ripple_texel), slope_gradient_x, slope_gradient_z);
    vec2 velocity = vec2(0.0);
    if (motion) {
        vec2 velocity_gradient_x, velocity_gradient_z;
        velocity = 16.0
                   * bilinearSlope(base_texel + ivec2(0, RIPPLE_SIDE), fract(ripple_texel), velocity_gradient_x,
                                   velocity_gradient_z);
    }
    return mat3(vec3(slope_gradient_x.x, velocity.x, slope_gradient_x.y),
                vec3(slope_gradient_z.x, velocity.y, slope_gradient_z.y), vec3(slope.x, 0.0, slope.y))
           * (KV_RIPPLES * weight / 16384.0);
}

// Treat the forward and back slopes differently. The facing arc catches
// the sky first. A softer rim remains when the camera looks straight down.
float ripple_sheen(vec2 slope, vec2 view_ray) {
    float steepness = length(slope);
    return (steepness - dot(slope, view_ray)) / (1.0 + 6.0 * steepness);
}

// The opaque reflection and the direct BRDF use the same film normal.
vec3 puddle_normal(vec3 position, vec3 face, vec3 normal, float coverage, out float disturbance) {
    disturbance = 0.0;
    if (coverage <= 0.0) return normal;
    float distance_to_eye = length(position);
    float footprint = render_pixel_span(distance_to_eye) * distance_to_eye / max(0.001, abs(position.y));
    vec2 slope = rainPatch(camera_to_grid(position), footprint, false)[2].xz;
    disturbance = coverage * ripple_sheen(slope, position.xz / distance_to_eye);
    return normalize(mix(normal, face - vec3(slope.x, 0.0, slope.y), coverage));
}
#endif
