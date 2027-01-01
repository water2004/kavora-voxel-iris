#ifndef KAVORA_SETTINGS
#define KAVORA_SETTINGS

// Each world entry supplies exactly one dimension. Ordinary shading
// decisions use constants. Only unavailable resources need preprocessing.
#ifdef KV_OVERWORLD
const bool is_overworld = true;
#else
const bool is_overworld = false;
#endif
#ifdef KV_END
const bool is_end = true;
#else
const bool is_end = false;
#endif
#ifdef KV_NETHER
const bool is_nether = true;
#else
const bool is_nether = false;
#endif

#include "/lib/core/viewport_options.glsl"

// Direct light and shadows
#define KV_SUN 1.0 // [0.0 0.25 0.5 0.7 0.85 1.0 1.15 1.3 1.5 1.75 2.0 2.25 2.5]
#define KV_MOON 0.6 // [0.1 0.25 0.4 0.6 0.8 1.0 1.5]
#define KV_SKY 1.0 // [0.5 0.7 0.85 1.0 1.15 1.3 1.5]
#define KV_LAMPS 1.0 // [0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_HELD 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_ITEM_LIGHTS 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_SHADOW_TAPS 9 // [4 6 9 12 16 24]
#define KV_SHADOW_SOFTNESS 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0 2.5]
#define KV_DETAILED_SHADOWS
#ifdef KV_DETAILED_SHADOWS
const bool detailed_block_shadows = true;
#else
const bool detailed_block_shadows = false;
#endif

// Indirect light and occlusion
#define KV_GI_RAYS 24 // [8 16 24 32 40]
#define KV_GI_STEPS 19 // [4 8 12 16 19 24 32 40 48]
#define KV_GI_INTERVAL 4 // [1 2 4 8]
#define KV_GI_FEEDBACK 1.0 // [0.0 0.25 0.5 0.75 1.0]
#define KV_GI_FILTER 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_BOUNCE 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_AO_STRENGTH 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
#define KV_DIFFUSE_TRACE
#ifdef KV_DIFFUSE_TRACE
const bool trace_diffuse = true;
#else
const bool trace_diffuse = false;
#endif
#define KV_DIFFUSE_SAMPLES 1 // [1 2 3 4]
#define KV_DIFFUSE_WEIGHT 0.85 // [0.25 0.5 0.65 0.75 0.85 0.95 1.0]

// Atmosphere and fog
#define KV_RAYLEIGH 1.0 // [0.65 0.8 1.0 1.2 1.5]
#define KV_OZONE 1.0 // [0.5 0.75 1.0 1.25 1.5]
#define KV_AEROSOL 1.0 // [0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_STARS 1.0 // [0.0 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_GALAXY 1.0 // [0.0 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_AURORA_MODE 1 // [0 1 2 3]
#define KV_AURORA 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0 2.5]
#define KV_AERIAL 1.0 // [0.0 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_HAZE_HEIGHT 132.0 // [32.0 64.0 96.0 132.0 172.0 256.0 384.0 512.0]
#define KV_MORNING_MIST 1.0 // [0.0 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_BIOMES 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
#define KV_FOG 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_FOG_PIXEL 8 // [8 10 12 16]
#define KV_FOG_LAMPS 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_FOG_INDIRECT 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_WOODLAND_MIST 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_SHAFTS 1.0 // [0.0 0.5 0.8 1.0 1.3 1.6 2.0]

// Clouds
#define KV_CLOUDS
#ifdef KV_CLOUDS
const bool render_clouds = is_overworld;
#else
const bool render_clouds = false;
#endif
#define KV_CLOUD_SEED 158912 // [0 158912 249441 322937 762719 998701]
#define KV_CLOUD_QUALITY 1 // [0 1 2]
#define KV_WIND 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0 3.0 4.0]
#define KV_COVER 1.0 // [0.0 0.25 0.5 0.75 0.85 0.9 0.95 1.0 1.05 1.1 1.15 1.25 1.5 1.75 2.0]
#define KV_DENSITY 1.0 // [0.1 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0 2.5]
#define KV_CUMULUS_ALTITUDE 0.0 // [-50.0 -25.0 0.0 50.0 100.0 200.0 350.0 500.0 750.0 1000.0]
#define KV_DECK_ALTITUDE 0.0 // [-900.0 -600.0 -300.0 0.0 300.0 600.0 900.0]
#define KV_DECK_THICKNESS 1.0 // [0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_RAIN_COVER 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_RAIN_DENSITY 1.0 // [0.1 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_RAIN_DECK_ALTITUDE 0.0 // [-900.0 -600.0 -300.0 0.0 300.0 600.0 900.0]
#define KV_RAIN_DECK_THICKNESS 1.0 // [0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_ICE_COVER 1.0 // [0.0 0.15 0.25 0.35 0.5 0.65 0.75 0.85 1.0 1.15 1.25 1.5 1.75 2.0]
#define KV_ICE_RIPPLES 0.35 // [0.0 0.1 0.2 0.25 0.3 0.35 0.4 0.5 0.6 0.7 0.75 0.8 0.9 1.0]
#define KV_ICE_DENSITY 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_ICE_DETAIL 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_CLOUD_SHADOW 1.0 // [0.0 0.25 0.5 0.75 1.0]
#define KV_CLOUD_BOUNCE 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_CLOUD_SCATTERING 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]
#define KV_SILVER_LINING 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 1.75 2.0]

// Precipitation and lightning
#define KV_RAIN_OPACITY 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_SNOW_OPACITY 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_WET 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
#define KV_SPLASHES 1.0 // [0.0 1.0]
#define KV_RIPPLES 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_LIGHTNING 1.0 // [0.0 0.1 0.25 0.5 0.75 1.0 1.25 1.5]
#define KV_CLOUD_FLASHES 1.0 // [0.0 0.5 1.0 1.5 2.0]

// Water and reflections
#define KV_CAUSTICS 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_SWELL 1.0 // [0.0 0.25 0.5 0.8 1.0 1.25 1.5 2.0]
#define KV_CHOP 1.0 // [0.0 0.25 0.5 0.8 1.0 1.25 1.5 2.0]
#define KV_WATER_DENSITY 1.0 // [0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_SSR_STEPS 24 // [8 12 16 20 24 32 48]

// Materials and foliage
#define KV_NORMAL 1.0 // [0.0 0.4 0.6 0.8 1.0 1.2 1.5]
#define KV_ROUGHNESS 1.0 // [0.5 0.7 0.85 1.0 1.15 1.3 1.5]
#define KV_PARALLAX
#ifdef KV_PARALLAX
const bool enable_parallax = true;
#else
const bool enable_parallax = false;
#endif
#define KV_HEIGHT 0.25 // [0.025 0.05 0.075 0.1 0.125 0.15 0.2 0.25 0.3 0.35 0.4 0.5]
#define KV_PARALLAX_SHADOW 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
#define KV_PARALLAX_SIDE 0.62 // [0.0 0.2 0.4 0.62 0.8 1.0]
#define KV_LEAF_LIGHT 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_GRASS_SSS 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_WAVING 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define KV_EMISSION 1.0 // [0.0 0.25 0.5 0.75 1.0 1.5 2.0]
#define KV_CORAL_GLOW
#ifdef KV_CORAL_GLOW
const bool enable_coral_glow = true;
#else
const bool enable_coral_glow = false;
#endif
#define KV_AMETHYST_GLOW
#ifdef KV_AMETHYST_GLOW
const bool enable_amethyst_glow = true;
#else
const bool enable_amethyst_glow = false;
#endif

// Temporal reconstruction and display
#define KV_TAA_HISTORY 1.0 // [0.25 0.5 0.75 0.85 0.9 0.95 1.0]
#if defined(KV_SR_JITTER) || defined(KV_PACK_TAA)
const bool temporal_sampling_enabled = true;
#else
const bool temporal_sampling_enabled = false;
#endif
#define KV_BLOOM 0.08 // [0.0 0.02 0.04 0.06 0.08 0.1 0.15 0.2]
#define KV_AUTO_EXPOSURE
#ifdef KV_AUTO_EXPOSURE
const bool enable_auto_exposure = true;
#else
const bool enable_auto_exposure = false;
#endif
#define KV_EV 0.0 // [-2.0 -1.5 -1.0 -0.5 -0.25 0.0 0.25 0.5 1.0 1.5 2.0]
#define KV_LOCAL_EXPOSURE 0.8 // [0.0 0.1 0.2 0.3 0.4 0.5 0.6 0.7 0.8 0.9 1.0]
#define KV_TONE_MAPPER 1 // [0 1]
#define KV_GAMMA 1.0 // [0.6 0.7 0.8 0.9 1.0 1.1 1.2 1.3 1.4 1.5]
#define KV_CONTRAST 1.0 // [0.8 0.85 0.9 0.95 1.0 1.05 1.1 1.15 1.2]
#define KV_TWILIGHT 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
#define KV_WARMTH 0.0 // [-1.0 -0.75 -0.5 -0.25 0.0 0.25 0.5 0.75 1.0]
#define KV_SATURATION 1.0 // [0.5 0.75 0.9 1.0 1.1 1.2 1.4]
#define KV_DEBUG 0 // [0 1 2 3 4 5 6 7 8]

#endif
