#ifndef KV_VIEW
#define KV_VIEW
#include "/lib/math.glsl"
uniform float viewWidth, viewHeight;
uniform int frameCounter;
uniform float frameTimeCounter, frameTime;
uniform vec3 cameraPosition, previousCameraPosition;
uniform mat4 gbufferModelView, gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse;
uniform mat4 gbufferPreviousModelView, gbufferPreviousProjection;
uniform vec3 sunPosition, shadowLightPosition;
const float SUN_RADIUS=.0265;
uniform float rainStrength, wetness;
uniform int isEyeInWater;
uniform vec3 fogColor;
uniform ivec2 eyeBrightnessSmooth;
uniform ivec3 cameraPositionInt;
uniform vec3 cameraPositionFract;
uniform float far;
uniform float nightVision;
uniform vec4 lightningBoltPosition;

vec2 pixelSize() { return 1./vec2(viewWidth,viewHeight); }
vec2 jitter(int frame) {
#ifdef KV_TAA
    const vec2 sequence[8]=vec2[8](vec2(.5,.333333),vec2(.25,.666667),vec2(.75,.111111),
        vec2(.125,.444444),vec2(.625,.777778),vec2(.375,.222222),vec2(.875,.555556),vec2(.0625,.888889));
    return sequence[frame&7]-vec2(.4453125,.5);
#else
    return vec2(0.);
#endif
}
vec2 currentJitter() { return jitter(frameCounter)*pixelSize(); }
vec3 playerPoint(vec2 uv,float depth) {
    vec3 v=projectPoint(gbufferProjectionInverse,vec3(uv-currentJitter(),depth)*2.-1.);
    return (gbufferModelViewInverse*vec4(v,1.)).xyz;
}
vec3 worldRay(vec2 uv) {
    // Rotation only. A walking bob can translate both view and projection.
    mat4 inv=gbufferModelViewInverse*gbufferProjectionInverse;
    vec2 xy=(uv-currentJitter())*2.-1.;
    vec4 a=inv*vec4(xy,-1.,1.), b=inv*vec4(xy,1.,1.);
    return normalize(b.xyz*a.w-a.xyz*b.w);
}
#ifdef KV_END
// FrameState's observer in the End is fixed to the disk plane.
vec3 sunDir() {return vec3(sin(1.254),cos(1.254),0.);}
vec3 keyDir() {return sunDir();}
#else
// Iris supplies positions in view space, including camera translation.
vec3 sunDir() { return normalize((gbufferModelViewInverse*vec4(sunPosition,1.)).xyz); }
vec3 keyDir() { return normalize((gbufferModelViewInverse*vec4(shadowLightPosition,1.)).xyz); }
#endif
vec3 toScreen(vec3 player) {
    vec4 q=gbufferProjection*gbufferModelView*vec4(player,1.);
    return vec3(.5+.5*q.xy/max(1e-6,q.w)+currentJitter(),q.w);
}
#endif
