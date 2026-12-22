#ifndef KV_CLOUD_STATE
#define KV_CLOUD_STATE
#include "/lib/view.glsl"
// CloudClipmap's submitted-frame state. The block is written by a single
// invocation before the independent workgroups for the four tori run.
#ifdef UPDATE_CLIPMAP
layout(std430, binding = KV_BIND_CLOUD_STATE) buffer CloudState {
#else
layout(std430, binding = KV_BIND_CLOUD_STATE) readonly buffer CloudState {
#endif
    ivec4 cloudWindow[4];
    vec4 cloudResidual[4];
    vec4 cloudPhase;
    vec4 icePhaseUV;
    vec4 weatherDrift;
    vec4 previousLight;
    int cloudRelight;
    int responseMask;
    float simulationDelta;
    float cloudClock;
    int validCloudState;
    float lastWeather;
    float lastThunder;
    float lastTimer;
};
uniform float thunderStrength;
const float CLOUD_SKY = 64000.;
const float CLOUD_BASE = 96.;
const float CLOUD_EXTENT = 3072.;
const float CLOUD_PITCH = 32.;
const vec4 CLOUD_LEVELS = vec4(0., 160., 384., 1000.);
const vec2 CLOUD_WIND = vec2(9.3969262, 3.4202014);
const uint cloudSeed = uint(KV_CLOUD_SEED);
const int cloudQuality = KV_CLOUD_QUALITY;
vec2 cloudAdvection(float altitude) {
    return KV_WIND*mix(CLOUD_WIND, vec2(26., 17.), smoothstep(3300., 5100., altitude));
}
float cloudCover() {return KV_COVER*mix(1., KV_RAIN_COVER, rainStrength); }
float cloudDensity() {return KV_DENSITY*mix(1., KV_RAIN_DENSITY, rainStrength); }
float viewMagnification() {return max(1., .70020754/max(.01, length(gbufferProjectionInverse[1].xyz))); }
#endif
