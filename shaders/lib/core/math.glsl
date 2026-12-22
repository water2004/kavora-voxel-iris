#ifndef KV_MATH
#define KV_MATH
#include "/lib/core/settings.glsl"
#include "/lib/core/materials.glsl"
#include "/lib/core/gbuffer.glsl"
#include "/lib/core/bindings.glsl"
float saturate(float v) { return clamp(v, 0.0, 1.0); }
float luminance(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
float peak(vec3 c) { return max(c.x, max(c.y, c.z)); }
float hash12(vec2 p) {
    vec3 v = fract(p.xyx*vec3(0.1031, 0.103, 0.0973));
    v += dot(v, v.yzx+33.33);
    return fract((v.x+v.y)*v.z);
}
vec3 safeUnit(vec3 v) { return v*inversesqrt(max(dot(v, v), 1e-14)); }
vec2 octEncode(vec3 v) {
    v /= max(1e-6, dot(abs(v), vec3(1.0)));
    if (v.z<0.0) v.xy = (1.0-abs(v.yx))*mix(vec2(-1.0), vec2(1.0), greaterThanEqual(v.xy, vec2(0.0)));
    return v.xy*0.5+0.5;
}
vec3 octDecode(vec2 e) {
    vec2 f = 2.0*e-1.0;
    vec3 n = vec3(f, 1.0-dot(abs(f), vec2(1.0)));
    n.xy -= sign(n.xy)*max(0.0, -n.z);
    return normalize(n);
}
vec3 projectPoint(mat4 m, vec3 p) {
    vec4 q = m*vec4(p, 1.0);
    return q.xyz/q.w;
}
#endif
