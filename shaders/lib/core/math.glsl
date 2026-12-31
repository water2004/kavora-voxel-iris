#ifndef KV_MATH
#define KV_MATH
#include "/lib/core/settings.glsl"
#include "/lib/core/materials.glsl"
#include "/lib/core/bindings.glsl"

float saturate(float value) {
    return clamp(value, 0.0, 1.0);
}

// Rec.709 perceived brightness (luminance) of a linear RGB color.
float luminance(vec3 linear_rgb) {
    return dot(linear_rgb, vec3(0.2126, 0.7152, 0.0722));
}

float peak(vec3 rgb) {
    return max(rgb.x, max(rgb.y, rgb.z));
}

// Fast deterministic 2D -> [0, 1) hash for procedural noise and jitter.
float hash12(vec2 uv) {
    vec3 state = fract(uv.xyx * vec3(0.1031, 0.103, 0.0973));
    state += dot(state, state.yzx + 33.33);
    return fract((state.x + state.y) * state.z);
}

// Zero has no preferred direction. Keep it zero when two directions cancel.
vec3 safe_normalize(vec3 vec_in) {
    return vec_in * inversesqrt(max(dot(vec_in, vec_in), 1e-14));
}

// UNORM octahedral encoding. Choose a nonzero sign on the axes so
// the negative Z pole folds to a corner rather than the positive pole.
vec2 encode_octahedral(vec3 unit_normal) {
    unit_normal /= max(1e-6, dot(abs(unit_normal), vec3(1.0)));
    if (unit_normal.z < 0.0) {
        vec2 sign_xy = mix(vec2(-1.0), vec2(1.0), greaterThanEqual(unit_normal.xy, vec2(0.0)));
        unit_normal.xy = (1.0 - abs(unit_normal.yx)) * sign_xy;
    }
    return unit_normal.xy * 0.5 + 0.5;
}

vec3 decode_octahedral(vec2 encoded_normal) {
    vec2 folded = 2.0 * encoded_normal - 1.0;
    vec3 normal = vec3(folded, 1.0 - dot(abs(folded), vec2(1.0)));
    normal.xy -= sign(normal.xy) * max(0.0, -normal.z);
    return normalize(normal);
}

vec3 project_point(mat4 proj_matrix, vec3 point_3d) {
    vec4 clip = proj_matrix * vec4(point_3d, 1.0);
    return clip.xyz / clip.w;
}
#endif
