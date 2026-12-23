#ifndef KV_MATH
#define KV_MATH
#include "/lib/core/settings.glsl"
#include "/lib/core/materials.glsl"
#include "/lib/core/gbuffer.glsl"
#include "/lib/core/bindings.glsl"

// Clamps a float into [0.0, 1.0].
float saturate(float value) {
    return clamp(value, 0.0, 1.0);
}

// Rec.709 perceived brightness (luminance) of a linear RGB color.
float luminance(vec3 linear_rgb) {
    return dot(linear_rgb, vec3(0.2126, 0.7152, 0.0722));
}

// Largest RGB channel value.
float peak(vec3 rgb) {
    return max(rgb.x, max(rgb.y, rgb.z));
}

// Fast deterministic 2D -> [0, 1) hash for procedural noise and jitter.
float hash12(vec2 uv) {
    vec3 state = fract(uv.xyx * vec3(0.1031, 0.103, 0.0973));
    state += dot(state, state.yzx + 33.33);
    return fract((state.x + state.y) * state.z);
}

// Normalizes a 3D vector to unit length without producing NaN when the input is near zero.
vec3 safeUnit(vec3 vec_in) {
    return vec_in * inversesqrt(max(dot(vec_in, vec_in), 1e-14));
}

// Compresses a 3D unit normal into 2 floats in [0.0, 1.0] using octahedral projection,
// so normals fit cleanly in two G-buffer channels instead of three.
vec2 octEncode(vec3 unit_normal) {
    unit_normal /= max(1e-6, dot(abs(unit_normal), vec3(1.0)));
    if (unit_normal.z < 0.0) {
        vec2 sign_xy = mix(vec2(-1.0), vec2(1.0), greaterThanEqual(unit_normal.xy, vec2(0.0)));
        unit_normal.xy = (1.0 - abs(unit_normal.yx)) * sign_xy;
    }
    return unit_normal.xy * 0.5 + 0.5;
}

// Reconstructs a 3D unit normal from its [0.0, 1.0] octahedral 2D encoding.
vec3 octDecode(vec2 encoded_normal) {
    vec2 folded = 2.0 * encoded_normal - 1.0;
    vec3 normal = vec3(folded, 1.0 - dot(abs(folded), vec2(1.0)));
    normal.xy -= sign(normal.xy) * max(0.0, -normal.z);
    return normalize(normal);
}

// Applies a 4x4 projective matrix to a 3D point and performs the perspective divide (xyz / w).
vec3 projectPoint(mat4 proj_matrix, vec3 point_3d) {
    vec4 clip = proj_matrix * vec4(point_3d, 1.0);
    return clip.xyz / clip.w;
}
#endif
