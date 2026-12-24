// The sky integrator stores sunlight and moonlight in the first two entries.
bool sun_is_key_light() {
    return dot(sunDir(), keyDir()) > 0.0;
}

vec3 atmosphericBeam() {
    return airLight(sun_is_key_light() ? 0 : 1) / AIR_PI;
}

// Apply the user's solar gain only to direct surface lighting.
vec3 keyLight() {
    float daylight = smoothstep(0.02, 0.38, sunDir().y) * (1.0 - rainStrength);
    float surface_gain = sun_is_key_light() ? mix(1.5, 2.5, daylight) * KV_SUN : 1.0;
    return atmosphericBeam() * surface_gain;
}

vec3 skyIrradiance() {
    vec3 skylight = max(airLight(6), vec3(0.005, 0.009, 0.018));
    return skylight * KV_SKY * skyReturn(viewerClimate());
}

vec3 ambientSky(vec3 surface_normal, float sky_access) {
    vec3 skylight = skyIrradiance();
    float ground_bounce = clamp(keyDir().y, 0.0, 1.0) * 0.10;
    vec3 ground_light = skylight * vec3(0.19, 0.23, 0.17) + atmosphericBeam() * ground_bounce;
    float upward_weight = 0.5 + 0.5 * surface_normal.y;
    return mix(ground_light, skylight * 0.82, upward_weight) * sky_access * sky_access;
}
