// The periodic field occupies one SSBO. Preserve all four half floats.
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_BODY_NOISE) buffer BodyNoise { uvec2 samples3D[]; };
int bodyIndex(ivec3 p) { return p.x+96*(p.y+96*p.z); }
vec4 cloudBody(vec3 uv) {
    vec3 at = fract(uv)*96.0-0.5;
    ivec3 p = ivec3(floor(at));
    vec3 f = fract(at);
    vec4 sum = vec4(0.0);
    for (int i = 0; i<8; i++) {
        ivec3 offset = (ivec3(i)>>ivec3(0, 1, 2))&1;
        vec3 w = mix(1.0-f, f, vec3(offset));
        uvec2 s = samples3D[bodyIndex((p+offset+96)%96)];
        sum += vec4(unpackHalf2x16(s.x), unpackHalf2x16(s.y))*(w.x*w.y*w.z);
    }
    return sum;
}
