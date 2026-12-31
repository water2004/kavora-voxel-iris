#ifndef KV_CLOUD_STATE
#define KV_CLOUD_STATE
#include "/lib/core/view.glsl"

// The four near cascades scroll in whole workgroups of material columns.
// Keep the window dimensions in sync with the Iris images and dispatches.
const int cloud_level_count = 4;
const int cloud_window_width = 256;
const int cloud_scroll_step = 8;
const float precipitation_cycle_seconds = 64.0;

// CloudClipmap's submitted-frame state. The block is written by a single
// invocation before the independent workgroups for the four tori run.
#ifdef UPDATE_CLIPMAP
layout(std430, binding = KV_BIND_CLOUD_STATE) buffer CloudState {
#else
layout(std430, binding = KV_BIND_CLOUD_STATE) readonly buffer CloudState {
#endif
    // XY is the unwrapped center in material cells. ZW is the scroll delta.
    ivec4 cloud_windows[cloud_level_count];
    // XY is the remaining camera offset in blocks. Z and W are pitch and inverse pitch.
    vec4 cloud_grid_offsets[cloud_level_count];
    vec2 detail_origin_xz;
    float updraft_turns;
    float precipitation_ceiling; // metres relative to the eye
    vec4 ice_phase_uv;          // XY carries the ice texture, ZW its regional weather map
    vec4 weather_drift_uv;      // two independent wind offsets in normalized FFT coordinates
    vec3 previous_cloud_sun;
    int refresh_optical_depth;
    int refresh_cloud_material;
    int cloud_refresh_mask;
    float cloud_delta_seconds;
    float cloud_seconds;
    int cloud_state_valid;
    float previous_rain;
    float previous_thunder;
    float previous_frame_seconds;

    // One channel at a time. Terrain strikes supersede distant sheet
    // lightning. All positions are relative to the current eye.
    vec4 discharge_origin;      // cloud origin, current radiance multiplier
    vec4 discharge_target;      // strike point or second cloud, elapsed seconds
    vec3 discharge_state;       // seed, ground flag, previous intensity
    vec4 previous_bolt_sample;  // unmodified Iris input, updated at game tick cadence
    vec4 lower_chord_offset;    // first reflected vertex, relative to impact
    vec4 upper_chord_offset;    // second reflected vertex, relative to impact

    // Wind transport of precipitation is independent of cloud speed.
    float precipitation_seconds; // seconds within the current 64 s cycle
    int precipitation_cycle;
};
uniform float thunderStrength;
const float CLOUD_SKY = 64000.0;
const float CLOUD_BASE = 96.0;
const float CLOUD_EXTENT = 3072.0;
// Beam probes span the main liquid-water layer in world metres.
const vec2 CLOUD_BEAM_HEIGHTS = vec2(224.0, 1764.0);
// A high cloud still receives direct sun after the terrain switches
// to moon shadows. Hand over when both liquid probes are dark.
const float LIQUID_TWILIGHT = -0.061;

// Each light has two adjacent sky-view texels spanning the change in
// incidence angle across a high cloud bank near the horizon.
const uint ICE_SUN_BEAM = 9u;
const uint ICE_MOON_BEAM = 11u;
const float ICE_BEAM_ALTITUDE = 5504.0;  // metres above world zero
const float ICE_TILT = 0.0062;
const float ICE_TWILIGHT = -0.074;

vec3 cloud_light_direction() {
    vec3 sun = sunDir();
    return sun.y < LIQUID_TWILIGHT ? -sun : sun;
}

const float cloud_shadow_pitch = 32.0;
const vec4 cloud_shadow_heights = vec4(0.0, 160.0, 384.0, 1000.0);
#include "/lib/cloud/wind.glsl"
const uint cloud_seed = uint(KV_CLOUD_SEED);
const int cloud_quality = KV_CLOUD_QUALITY;
// cloud_delta_seconds already includes the user's wind speed. Both history
// lookups need displacement in blocks over this frame, including at zero wind.
vec2 cloud_displacement(float altitude) {
    vec2 velocity = mix(CLOUD_WIND, transpose(ICE_AXES) * ICE_WIND, smoothstep(3300.0, 5100.0, altitude));
    return velocity * cloud_delta_seconds;
}

float cloud_coverage() {
    return KV_COVER * mix(1.0, KV_RAIN_COVER, rainStrength);
}

// In overcast conditions the space between individual clouds fills
// progressively with layered condensate. Keep this envelope independent
// of the templates and use it in every distance band.
float deck_fraction() {
    float rain_deck = smoothstep(0.04, 0.86, rainStrength) * saturate(cloud_coverage());
    return max(rain_deck, smoothstep(1.07, 1.83, cloud_coverage()));
}

// Height and depth of the unperturbed precipitation layer. The sky
// sees the average over many columns. Using the exact column overhead
// would change the entire sky whenever a crest moved across the eye.
float storm_deck_base(float rain, float storm, float variation) {
    float base = mix(1530.0, 835.0, rain) - 284.0 * storm;
    return clamp(base + variation + KV_DECK_ALTITUDE + KV_RAIN_DECK_ALTITUDE * rain, 290.0, 2070.0);
}

float storm_deck_thickness(float rain, float storm, float variation) {
    float depth = 346.0 + 97.0 * rain + 171.0 * storm;
    return clamp(depth + variation, 67.0, 1140.0) * KV_DECK_THICKNESS * mix(1.0, KV_RAIN_DECK_THICKNESS, rain);
}

// Rain affects the air even above cloud. Only the unresolved overhead
// veil disappears when flying out of the liquid layer.
float overhead_rain() {
    float base = storm_deck_base(rainStrength, thunderStrength, 0.0);
    float top = min(base + storm_deck_thickness(rainStrength, thunderStrength, 0.0), CLOUD_BASE + CLOUD_EXTENT);
    return rainStrength * (1.0 - smoothstep(base, top, cameraPosition.y));
}

float cloud_density_scale() {
    return KV_DENSITY * mix(1.0, KV_RAIN_DENSITY, rainStrength);
}

float view_magnification() {
    return max(1.0, 0.70020754 / max(0.01, length(gbufferProjectionInverse[1].xyz)));
}
#endif
