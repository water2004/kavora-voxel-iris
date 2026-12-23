#ifndef RAIN_RIPPLE_GLSL
#define RAIN_RIPPLE_GLSL

#include "/lib/sky/rain_field.glsl"

vec2 signedPair(uint code) {
    int x = bitfieldExtract(int(code), 0, 16);
    int y = int(code-uint(x))>>16;
    return vec2(x, y);
}

vec2 bilinearSlope(ivec2 q, vec2 f, out vec2 dx, out vec2 dz) {
    vec2 a = signedPair(slopes[slopeIndex(q)]);
    vec2 b = signedPair(slopes[slopeIndex(q+ivec2(1, 0))]);
    vec2 c = signedPair(slopes[slopeIndex(q+ivec2(0, 1))]);
    vec2 d = signedPair(slopes[slopeIndex(q+ivec2(1))]);
    dx = mix(b-a, d-c, f.y)*32.0;
    dz = mix(c-a, d-b, f.x)*32.0;
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Same differential layout as the continuous wind-wave bands. Never
// mix two stacked surfaces that share a column but have different roofs.
mat3 rainPatch(vec3 p, float footprint, bool motion) {
#ifndef KV_OVERWORLD
    return mat3(0.0);
#else
    if (rainStrength <= 0.0 || KV_RIPPLES <= 0.0 || footprint >= 0.12) return mat3(0.0);
    vec2 xz = p.xz-floor(eyePoint().xz);
    float d = length(xz);
    if (d >= 7.8) return mat3(0.0);
    ivec2 column = precipitationAt(ivec2(floor(p.xz)));
    int top = column.x;
    if (column.y != 1 || abs(p.y-float(top))>0.75) return mat3(0.0);
    float weight = (1.0-smoothstep(6.0, 7.8, d))*(1.0-smoothstep(0.025, 0.12, footprint));
    vec2 pos = xz*32.0+255.5;
    ivec2 q = ivec2(floor(pos));
    vec2 dx, dz;
    vec2 slope = bilinearSlope(q, fract(pos), dx, dz);
    vec2 velocity = vec2(0.0);
    if (motion) {
        vec2 a, b;
        velocity = 16.0*bilinearSlope(q+ivec2(0, 512), fract(pos), a, b);
    }
    return mat3(vec3(dx.x, velocity.x, dx.y), vec3(dz.x, velocity.y, dz.y), vec3(slope.x, 0.0, slope.y))*(KV_RIPPLES*weight/16384.0);
#endif
}
#endif
