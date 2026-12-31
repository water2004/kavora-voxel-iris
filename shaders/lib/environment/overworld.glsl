vec3 atmospheric_beam() {
    return eye_beam_over_pi();
}

// Apply the user's solar gain only to direct surface lighting.
vec3 surface_beam() {
    float daylight = smoothstep(0.02, 0.38, world_sun_direction().y) * (1.0 - rainStrength);
    float surface_gain = sun_is_key_light() ? mix(1.5, 2.5, daylight) * KV_SUN : 1.0;
    return atmospheric_beam() * surface_gain;
}

vec3 diffuse_sky_light() {
    vec3 skylight = max(sky_probe(all_sky_diffuse), vec3(0.005, 0.009, 0.018));
    return skylight * KV_SKY * biome_sky_tint(viewer_climate());
}

vec3 ambient_sky(vec3 surface_normal, float sky_access) {
    vec3 skylight = diffuse_sky_light();
    float ground_bounce = clamp(key_light_direction().y, 0.0, 1.0) * 0.10;
    vec3 ground_light = skylight * vec3(0.19, 0.23, 0.17) + atmospheric_beam() * ground_bounce;
    float upward_weight = 0.5 + 0.5 * surface_normal.y;
    return mix(ground_light, skylight * 0.82, upward_weight) * sky_access * sky_access;
}
