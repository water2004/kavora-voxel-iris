#ifndef KV_CLIMATE
#define KV_CLIMATE

// Smoothed biome climate weights computed in shaders.properties (swamp, desert/mesa, snowy, ocean).
uniform float kvMarsh, kvDust, kvFrost, kvSea;

// Returns the 4-channel biome climate vector (marsh, dust, frost, sea) scaled by KV_BIOMES.
vec4 viewer_climate() {
    if (!is_overworld) return vec4(0.0);
    return KV_BIOMES * vec4(kvMarsh, kvDust, kvFrost, kvSea);
}

// Biome-dependent tint multiplier for diffuse ambient sky light (brighter over snow, warmer over desert).
vec3 biome_sky_tint(vec4 climate) {
    return vec3(1.0) + climate.x * vec3(-0.17, 0.055, -0.09) + climate.y * vec3(0.21, 0.065, -0.13)
           + climate.z * vec3(0.08, 0.235, 0.37) + climate.w * vec3(-0.095, 0.05, 0.12);
}

// Biome-dependent color tint for distant atmospheric haze.
vec3 haze_tint(vec4 climate) {
    return vec3(1.0) + climate.x * vec3(-0.12, 0.035, -0.045) + climate.y * vec3(0.21, 0.01, -0.22)
           + climate.z * vec3(-0.045, 0.025, 0.095) + climate.w * vec3(-0.12, 0.04, 0.105);
}

float storm_haze_density(vec4 climate, float rain_amount) {
    return 0.0035 * rain_amount * (1.0 - 0.85 * climate.y + 0.24 * climate.z);
}

// Sea-level atmospheric haze extinction density (in inverse blocks), modulated by biome and rain.
float haze_density(vec4 climate, float rain_amount) {
    // Let the molecular atmosphere carry most of a dry afternoon.
    // The separate mist banks and rain term still set wet visibility.
    float dry_daylight = smoothstep(0.12, 0.51, world_sun_direction().y) * (1.0 - rain_amount);
    float aerosol = 0.00072 + dot(climate, vec4(0.00076, 0.00048, 0.00025, 0.00054));
    return aerosol * (1.0 - 0.61 * dry_daylight) + storm_haze_density(climate, rain_amount);
}

// Underwater RGB absorption/extinction coefficients per block (marsh water absorbs blue, ocean water stays clearer).
vec3 biome_water_extinction(vec4 climate) {
    return (vec3(0.153, 0.071, 0.047) + vec3(0.028, 0.026, 0.128) * climate.x * climate.x
            + vec3(0.049, 0.032, 0.054) * climate.y - vec3(0.037, 0.022, 0.014) * climate.z
            - vec3(0.012, 0.021, 0.012) * climate.w)
           * KV_WATER_DENSITY;
}

// Underwater suspended-particle scattering coefficient.
float water_particle_density(vec4 climate) {
    return 0.0119 * KV_WATER_DENSITY * (1.0 + dot(climate, vec4(0.86, 0.57, -0.35, -0.18)));
}
#endif
