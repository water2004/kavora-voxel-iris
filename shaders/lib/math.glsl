#ifndef KV_MATH
#define KV_MATH
#include "/lib/settings.glsl"
#include "/lib/materials.glsl"
#include "/lib/gbuffer.glsl"
#include "/lib/bindings.glsl"
float saturate(float v) { return clamp(v, 0.0, 1.0); }
float luminance(vec3 c) { return dot(c, vec3(.2126, .7152, .0722)); }
float peak(vec3 c) { return max(c.x, max(c.y, c.z)); }
float hash12(vec2 p) {
    vec3 v = fract(p.xyx*vec3(.1031, .103, .0973));
    v += dot(v, v.yzx+33.33);
    return fract((v.x+v.y)*v.z);
}
vec3 safeUnit(vec3 v) { return v*inversesqrt(max(dot(v, v), 1e-14)); }
vec2 octEncode(vec3 v) {
    v /= max(1e-6, dot(abs(v), vec3(1.)));
    if (v.z<0.) v.xy = (1.-abs(v.yx))*mix(vec2(-1.), vec2(1.), greaterThanEqual(v.xy, vec2(0.)));
    return v.xy*.5+.5;
}
vec3 octDecode(vec2 e) {
    vec2 f = 2.*e-1.;
    vec3 n = vec3(f, 1.-dot(abs(f), vec2(1.)));
    n.xy -= sign(n.xy)*max(0., -n.z);
    return normalize(n);
}
vec3 projectPoint(mat4 m, vec3 p) {
    vec4 q = m*vec4(p, 1.);
    return q.xyz/q.w;
}
#endif
