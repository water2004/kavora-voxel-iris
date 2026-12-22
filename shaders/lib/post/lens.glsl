// A static observer fifteen Schwarzschild radii from the central mass.
// All ray planes are equivalent by symmetry. Concentrate columns about
// the unstable photon orbit, where a linear angle warp loses the ring.
const float ORBIT_PI = 3.141592653589793;
const float OBSERVER_U = 1.0/15.0;
const float ORBIT_FACTOR = OBSERVER_U*sqrt(1.0-OBSERVER_U);
const float CRITICAL_ANGLE = asin(2.59807621135*ORBIT_FACTOR);
const int ORBIT_WIDTH = 1024;
const int ORBIT_POLE = 256;
const int ORBIT_ARC = 128;

float orbitAngle(int column) {
    float x = float(column-ORBIT_POLE);
    float w = x<0.0 ? float(ORBIT_POLE) : float(ORBIT_WIDTH-ORBIT_POLE-1);
    x /= w;
    return CRITICAL_ANGLE+x*x*(x<0.0 ? -CRITICAL_ANGLE : ORBIT_PI-CRITICAL_ANGLE);
}

float orbitColumn(float angle) {
    float x = angle-CRITICAL_ANGLE;
    float lo = -float(ORBIT_POLE)*sqrt(max(0.0, -x/CRITICAL_ANGLE));
    float hi = float(ORBIT_WIDTH-ORBIT_POLE-1)*sqrt(max(0.0, x/(ORBIT_PI-CRITICAL_ANGLE)));
    return (float(ORBIT_POLE)+0.5+lo+hi)/float(ORBIT_WIDTH);
}
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_ORBITS) buffer Orbits { uvec2 paths[]; };
vec4 pathAt(ivec2 pixel) {
    pixel = clamp(pixel, ivec2(0), ivec2(ORBIT_WIDTH-1, ORBIT_ARC));
    uvec2 bits = paths[pixel.y*ORBIT_WIDTH+pixel.x];
    return vec4(unpackHalf2x16(bits.x), unpackHalf2x16(bits.y));
}
vec4 orbitPath(vec2 uv) {
    vec2 coord = uv*vec2(ORBIT_WIDTH, ORBIT_ARC+1)-0.5;
    ivec2 p = ivec2(floor(coord));
    vec2 w = fract(coord);
    return mix(mix(pathAt(p), pathAt(p+ivec2(1, 0)), w.x),
               mix(pathAt(p+ivec2(0, 1)), pathAt(p+ivec2(1)), w.x), w.y);
}
