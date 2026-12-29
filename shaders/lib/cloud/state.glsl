#ifndef KV_CLOUD_STATE
#define KV_CLOUD_STATE
#include "/lib/core/view.glsl"

// The four near cascades scroll in whole workgroups of material columns.
// Keep the window dimensions in sync with the Iris images and dispatches.
const int cloud_level_count = 4;
const int cloud_window_width = 256;
const int cloud_scroll_step = 8;

// CloudClipmap's submitted-frame state. The block is written by a single
// invocation before the independent workgroups for the four tori run.
#ifdef UPDATE_CLIPMAP
layout(std430, binding = KV_BIND_CLOUD_STATE) buffer CloudState {
#else
layout(std430, binding = KV_BIND_CLOUD_STATE) readonly buffer CloudState {
#endif
    // XY is the unwrapped center in material cells. ZW is the scroll delta.
    ivec4 cloudWindow[cloud_level_count];
    // XY is the remaining camera offset in blocks. Z and W are pitch and inverse pitch.
    vec4 cloudResidual[cloud_level_count];
    vec2 detailOrigin;
    float updraftTurns;
    float precipitationCeiling; // metres relative to the eye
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

    // One channel at a time. Terrain strikes supersede distant sheet
    // lightning. All positions are relative to the current eye.
    vec4 flashStart;    // cloud origin, current radiance multiplier
    vec4 flashEnd;      // strike point or second cloud, elapsed seconds
    vec3 flashTiming;   // seed, ground flag, previous intensity
    vec4 lastBoltSample; // unmodified Iris input, updated at game tick cadence
    vec4 flashLower;    // first reflected vertex, relative to impact
    vec4 flashUpper;    // second reflected vertex, relative to impact

    // Wind transport of precipitation is independent of cloud speed.
    float precipitationTime; // seconds within the current 64 s cycle
    int precipitationCycle;
};
uniform float thunderStrength;
const float CLOUD_SKY = 64000.0;
const float CLOUD_BASE = 96.0;
const float CLOUD_EXTENT = 3072.0;
const float CLOUD_PITCH = 32.0;
const vec4 CLOUD_LEVELS = vec4(0.0, 160.0, 384.0, 1000.0);
const vec2 CLOUD_WIND = vec2(9.3969262, 3.4202014);
const uint cloudSeed = uint(KV_CLOUD_SEED);
const int cloudQuality = KV_CLOUD_QUALITY;
// simulationDelta already includes the user's wind speed. Both history
// lookups need displacement in blocks over this frame, including at zero wind.
vec2 cloud_displacement(float altitude) {
    vec2 velocity = mix(CLOUD_WIND, vec2(26.0, 17.0), smoothstep(3300.0, 5100.0, altitude));
    return velocity * simulationDelta;
}

float cloudCover() {
    return KV_COVER * mix(1.0, KV_RAIN_COVER, rainStrength);
}

// Coverage selects which parcels can condense. Apply it after the weather
// field (including rain) so zero clears every layer without changing the
// optical density of a surviving cloud.
float cloud_availability(float humidity) {
    float cover = cloudCover();
    return saturate(humidity * min(cover, 1.0) + 0.48 * max(0.0, cover - 1.0));
}

float cloudDensity() {
    return KV_DENSITY * mix(1.0, KV_RAIN_DENSITY, rainStrength);
}

float viewMagnification() {
    return max(1.0, 0.70020754 / max(0.01, length(gbufferProjectionInverse[1].xyz)));
}
#endif
