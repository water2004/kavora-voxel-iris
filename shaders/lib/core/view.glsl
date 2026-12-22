#ifndef KV_VIEW
#define KV_VIEW
#include "/lib/core/math.glsl"
uniform int frameCounter;
#include "/lib/core/viewport.glsl"
uniform float frameTimeCounter, frameTime;
uniform vec3 cameraPosition, previousCameraPosition;
uniform mat4 gbufferModelView, gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse;
uniform mat4 gbufferPreviousModelView, gbufferPreviousProjection;
uniform vec3 sunPosition, shadowLightPosition;
const float SUN_RADIUS = 0.0265;
uniform float rainStrength, wetness;
uniform int isEyeInWater;
uniform vec3 fogColor;
uniform ivec2 eyeBrightnessSmooth;
uniform ivec3 cameraPositionInt;
uniform vec3 cameraPositionFract;
uniform float far;
uniform float nightVision;
uniform vec4 lightningBoltPosition;

vec3 playerPoint(vec2 uv, float depth) {
    vec3 v = projectPoint(gbufferProjectionInverse, vec3(uv-currentJitter(), depth)*2.0-1.0);
    return (gbufferModelViewInverse*vec4(v, 1.0)).xyz;
}
vec3 worldRay(vec2 uv) {
    // Rotation only. A walking bob can translate both view and projection.
    mat4 inv = gbufferModelViewInverse*gbufferProjectionInverse;
    vec2 xy = (uv-currentJitter())*2.0-1.0;
    vec4 a = inv*vec4(xy, -1.0, 1.0), b = inv*vec4(xy, 1.0, 1.0);
    return normalize(b.xyz*a.w-a.xyz*b.w);
}
#ifdef KV_END
// FrameState's observer in the End is fixed to the disk plane.
vec3 sunDir() {return vec3(sin(1.254), cos(1.254), 0.0); }
vec3 keyDir() {return sunDir(); }
#else
// Iris supplies positions in view space, including camera translation.
vec3 sunDir() { return normalize((gbufferModelViewInverse*vec4(sunPosition, 1.0)).xyz); }
vec3 keyDir() { return normalize((gbufferModelViewInverse*vec4(shadowLightPosition, 1.0)).xyz); }
#endif
vec3 toScreen(vec3 player) {
    vec4 q = gbufferProjection*gbufferModelView*vec4(player, 1.0);
    return vec3(0.5+0.5*q.xy/max(1e-6, q.w)+currentJitter(), q.w);
}
#endif
