#ifndef KV_VIEW
#define KV_VIEW
#include "/lib/core/math.glsl"
#include "/lib/core/projection.glsl"

// Frame and camera uniforms provided by Iris every frame.
#include "/lib/core/viewport.glsl"
uniform float frameTimeCounter, frameTime;
uniform vec3 cameraPosition, previousCameraPosition;
// Camera view/projection matrices for the current frame and previous frame (for temporal reprojection).
uniform mat4 gbufferModelView, gbufferModelViewInverse, gbufferProjection;
uniform mat4 gbufferPreviousModelView, gbufferPreviousProjection;
// Sun and active shadow-casting light positions in camera space (provided by Iris).
uniform vec3 sunPosition, shadowLightPosition;
const float SUN_RADIUS = 0.0265;
uniform float rainStrength, wetness;
// 0 = air, 1 = water, 2 = lava, 3 = powder snow (provided by Iris).
uniform int isEyeInWater;
uniform vec3 fogColor;
// Smoothed vanilla (block_light, sky_light) at the camera eye, range 0..240.
uniform ivec2 eyeBrightnessSmooth;
// Split high-precision camera world position: cameraPositionInt + cameraPositionFract = exact world pos.
uniform ivec3 cameraPositionInt, previousCameraPositionInt;
uniform vec3 cameraPositionFract, previousCameraPositionFract;

uniform float far;
uniform float nightVision;
uniform vec4 lightningBoltPosition;

vec3 camera_displacement() {
    return cameraPosition - previousCameraPosition;
}

// Water gusts and swaying plants must return to the same phase when
// Iris rolls its one-hour timer over. Round only the constant rates.
vec2 wind_phase(vec2 radians_per_second) {
    const float fundamental = 6.28318530718 / 3600.0;
    return frameTimeCounter * (round(radians_per_second / fundamental) * fundamental);
}

// Projected height in blocks at the given distance along the view axis.
float projected_view_height(float distance_to_eye) {
    return 2.0 * length(gbufferProjectionInverse[1].xyz) * distance_to_eye;
}

// Texture filtering and intersections use the scene's sampling grid.
float render_pixel_span(float distance_to_eye) {
    return projected_view_height(distance_to_eye) / renderSize().y;
}

// The angular width of an output pixel is independent of render scale.
float display_pixel_angle() {
    return projected_view_height(1.0) / displaySize().y;
}

// Reconstructs a 3D position relative to the camera (world axes, origin at eye)
// from a logical screen UV in [0, 1] and a hardware depth buffer sample in [0, 1].
vec3 playerPoint(vec2 screen_uv, float depth_buffer_val) {
    vec3 ndc_pos = vec3(screen_uv - current_jitter_uv(), depth_buffer_val) * 2.0 - 1.0;
    vec3 camera_space_pos = projectPoint(gbufferProjectionInverse, ndc_pos);
    return (gbufferModelViewInverse * vec4(camera_space_pos, 1.0)).xyz;
}

// Computes the unit world-space ray direction from the camera through a logical screen UV in [0, 1].
// Unprojects both near (z = -1) and far (z = +1) points to cancel walking view-bob translation.
vec3 worldRay(vec2 screen_uv) {
    mat4 clip_to_world = gbufferModelViewInverse * gbufferProjectionInverse;
    vec2 ndc_xy = (screen_uv - current_jitter_uv()) * 2.0 - 1.0;
    vec4 near_pt = clip_to_world * vec4(ndc_xy, -1.0, 1.0);
    vec4 far_pt = clip_to_world * vec4(ndc_xy, 1.0, 1.0);
    return normalize(far_pt.xyz * near_pt.w - near_pt.xyz * far_pt.w);
}

#ifdef KV_END
// In the End, the main light comes from the fixed accretion disk direction.
vec3 sunDir() {
    return vec3(sin(1.254), cos(1.254), 0.0);
}

vec3 keyDir() {
    return sunDir();
}
#else
// Unit direction toward the sun (sunDir) and the active shadow caster (keyDir: sun by day, moon by night) in world axes.
vec3 sunDir() {
    return normalize((gbufferModelViewInverse * vec4(sunPosition, 1.0)).xyz);
}

vec3 keyDir() {
    return normalize((gbufferModelViewInverse * vec4(shadowLightPosition, 1.0)).xyz);
}
#endif

// Projects a camera-relative world position to (screen_uv_x, screen_uv_y, linear_distance_w).
vec3 toScreen(vec3 pos_relative_to_camera) {
    vec4 clip = gbufferProjection * gbufferModelView * vec4(pos_relative_to_camera, 1.0);
    return vec3(0.5 + 0.5 * clip.xy / max(1e-6, clip.w) + current_jitter_uv(), clip.w);
}
#endif
