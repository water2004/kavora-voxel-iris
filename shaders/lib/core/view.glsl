#ifndef KV_VIEW
#define KV_VIEW
#include "/lib/core/settings.glsl"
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

// Subtract integer origins before adding the fractional eye position at large world coordinates.
uniform ivec3 cameraPositionInt, previousCameraPositionInt;
uniform vec3 cameraPositionFract, previousCameraPositionFract;

uniform float far;
uniform float nightVision;
uniform vec4 lightningBoltPosition;

float eye_sky_access() {
    return float(eyeBrightnessSmooth.y) / 240.0;
}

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
    return projected_view_height(distance_to_eye) / render_extent().y;
}

// The angular width of an output pixel is independent of render scale.
float display_pixel_angle() {
    return projected_view_height(1.0) / display_extent().y;
}

// The near and Voxy projections have separate hardware depth ranges.
// Both use logical viewport UVs and the same pixel jitter.
vec3 scene_ndc(vec2 screen_uv, float hardware_depth) {
    return vec3(screen_uv - current_jitter_uv(), hardware_depth) * 2.0 - 1.0;
}

// World axes, origin at the eye. Only use with the near camera depth.
vec3 reconstruct_world_offset(vec2 screen_uv, float hardware_depth) {
    vec3 ndc_position = scene_ndc(screen_uv, hardware_depth);
    vec3 view_position = project_point(gbufferProjectionInverse, ndc_position);
    return (gbufferModelViewInverse * vec4(view_position, 1.0)).xyz;
}

// Unproject both ends of the ray to cancel the view-bob translation.
// Taking the homogeneous difference also works with a far point at infinity.
vec3 world_view_ray(vec2 screen_uv) {
    mat4 clip_to_world = gbufferModelViewInverse * gbufferProjectionInverse;
    vec2 ndc_xy = (screen_uv - current_jitter_uv()) * 2.0 - 1.0;
    vec4 near_homogeneous = clip_to_world * vec4(ndc_xy, -1.0, 1.0);
    vec4 far_homogeneous = clip_to_world * vec4(ndc_xy, 1.0, 1.0);
    return normalize(far_homogeneous.xyz * near_homogeneous.w - near_homogeneous.xyz * far_homogeneous.w);
}

#ifdef KV_END
// In the End, the main light comes from the fixed accretion disk direction.
vec3 world_sun_direction() {
    return vec3(sin(1.254), cos(1.254), 0.0);
}

vec3 key_light_direction() {
    return world_sun_direction();
}
#else
// The sun sets below the horizon. The active shadow caster switches to the moon.
vec3 world_sun_direction() {
    return normalize((gbufferModelViewInverse * vec4(sunPosition, 1.0)).xyz);
}

vec3 key_light_direction() {
    return normalize((gbufferModelViewInverse * vec4(shadowLightPosition, 1.0)).xyz);
}
#endif

// XY returns jittered logical UVs. Z keeps the signed clip W for near-plane tests.
vec3 project_to_screen(vec3 pos_relative_to_camera) {
    vec4 clip = gbufferProjection * gbufferModelView * vec4(pos_relative_to_camera, 1.0);
    return vec3(0.5 + 0.5 * clip.xy / max(1e-6, clip.w) + current_jitter_uv(), clip.w);
}
#endif
