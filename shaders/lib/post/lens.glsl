// A static observer fifteen Schwarzschild radii from the central mass.
// All ray planes are equivalent by symmetry. Concentrate columns about
// the unstable photon orbit, where a linear angle warp loses the ring.
const float ORBIT_PI = 3.141592653589793;
const float OBSERVER_U = 1.0 / 15.0;
const float ORBIT_FACTOR = OBSERVER_U * sqrt(1.0 - OBSERVER_U);
const float CRITICAL_ANGLE = asin(2.59807621135 * ORBIT_FACTOR);
const int ORBIT_WIDTH = 1024;
const int ORBIT_POLE = 256;
const int ORBIT_ARC = 128;

float orbit_angle(int column) {
    float column_offset = float(column - ORBIT_POLE);
    float column_span = column_offset < 0.0 ? float(ORBIT_POLE) : float(ORBIT_WIDTH - ORBIT_POLE - 1);
    column_offset /= column_span;
    return CRITICAL_ANGLE
           + column_offset * column_offset * (column_offset < 0.0 ? -CRITICAL_ANGLE : ORBIT_PI - CRITICAL_ANGLE);
}

float orbit_column(float angle) {
    float angle_offset = angle - CRITICAL_ANGLE;
    float lower_offset = -float(ORBIT_POLE) * sqrt(max(0.0, -angle_offset / CRITICAL_ANGLE));
    float upper_offset =
        float(ORBIT_WIDTH - ORBIT_POLE - 1) * sqrt(max(0.0, angle_offset / (ORBIT_PI - CRITICAL_ANGLE)));
    return (float(ORBIT_POLE) + 0.5 + lower_offset + upper_offset) / float(ORBIT_WIDTH);
}
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_ORBITS) buffer Orbits {
    uvec2 paths[];
};
vec4 fetch_orbit(ivec2 pixel) {
    pixel = clamp(pixel, ivec2(0), ivec2(ORBIT_WIDTH - 1, ORBIT_ARC));
    uvec2 bits = paths[pixel.y * ORBIT_WIDTH + pixel.x];
    return vec4(unpackHalf2x16(bits.x), unpackHalf2x16(bits.y));
}

vec4 sample_orbit_path(vec2 uv) {
    vec2 coord = uv * vec2(ORBIT_WIDTH, ORBIT_ARC + 1) - 0.5;
    ivec2 base_texel = ivec2(floor(coord));
    vec2 texel_fraction = fract(coord);
    return mix(mix(fetch_orbit(base_texel), fetch_orbit(base_texel + ivec2(1, 0)), texel_fraction.x),
               mix(fetch_orbit(base_texel + ivec2(0, 1)), fetch_orbit(base_texel + ivec2(1)), texel_fraction.x),
               texel_fraction.y);
}
