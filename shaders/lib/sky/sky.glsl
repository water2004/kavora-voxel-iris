#include "/lib/sky/lightning.glsl"
#ifdef KV_END
#include "/lib/sky/void.glsl"
#else
#include "/lib/sky/galaxy.glsl"
#endif

#ifdef KV_OVERWORLD
#include "/lib/sky/moon.glsl"
#include "/lib/sky/aurora.glsl"

// Visible solar disc brightness attenuated by rain.
vec3 solar_disc() {
    return (56.0 / AIR_PI) * sky_probe(sun_at_eye) * (1.0 - overhead_rain());
}

// Draws the crisp sun square or shaded moon disc when the view ray aligns with the sun/moon axis.
vec3 celestial_discs(vec3 ray_dir, vec3 sun_dir) {
    float cos_angle = dot(ray_dir, sun_dir);
    if (abs(cos_angle) < 0.9985) return vec3(0.0);

    vec3 disc_right = normalize(cross(sun_dir, abs(sun_dir.z) < 0.98 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
    vec2 disc_uv = vec2(dot(disc_right, ray_dir), dot(cross(sun_dir, disc_right), ray_dir));
    float sun_square_mask = 1.0 - smoothstep(0.025, 0.028, max(abs(disc_uv.x), abs(disc_uv.y)));

    float pixel_angle = render_pixel_span(1.0);
    vec3 moon_radiance = sky_probe(moon_at_eye) / vec3(0.157, 0.244, 0.322) * (1.0 - overhead_rain());
    float horizon_cos = horizon_cosine(eye_altitude_km());
    vec3 body_color = cos_angle > 0.0 ? solar_disc() * sun_square_mask
                                      : moon_radiance * lunar_disc(disc_uv / 0.033, moonPhase, pixel_angle / 0.033);
    return body_color * smoothstep(horizon_cos - 0.004, horizon_cos + 0.004, ray_dir.y);
}
#endif

// Evaluates total sky radiance along world-space unit direction ray_dir for the active dimension:
//   Overworld: physical atmosphere + sun/moon discs + Milky Way & stars + procedural aurora
//   End:       black-hole accretion disk & void sky (4x supersampled near sharp limbs)
//   Nether:    ambient cavern fog color
vec3 sky_radiance_for_pixel(vec3 ray_dir, vec2 pixel_center) {
#ifdef KV_OVERWORLD
    vec3 sun_dir = world_sun_direction();
    vec3 radiance = atmospheric_radiance(ray_dir, sun_dir, rainStrength) + storm_sky(ray_dir, 0.0);
    radiance += celestial_discs(ray_dir, sun_dir);
    float star_visibility = stellar_visibility(ray_dir);
    if (star_visibility > 0.0) {
        vec3 galactic_dir = galactic_view_direction(ray_dir);
        vec3 galaxy = milky_way(galactic_dir, render_pixel_span(1.0));
        radiance += (galaxy + KV_STARS * foreground_stars(galactic_dir)) * star_visibility;
    }
    radiance += aurora_radiance(ray_dir, pixel_center);
    return radiance;
#elif defined(KV_END)
    float pixel_angle = render_pixel_span(1.0);
    vec3 planet_center, planet_north;
    planet_frame(planet_center, planet_north);
    const float limb_cosine = sqrt(1.0 - ringed_planet_radius * ringed_planet_radius);
    bool near_limb = abs(dot(ray_dir, planet_center) - limb_cosine) < 0.005;
    bool near_photon_ring = abs(dot(ray_dir, world_sun_direction()) - cos(CRITICAL_ANGLE)) < 0.0015;
    bool near_disk_edge = abs(dot(ray_dir, planet_north)) < 0.026 && abs(dot(planet_center, planet_north)) < 0.07;
    if (!(near_limb || near_photon_ring || near_disk_edge)) return end_sky(ray_dir, pixel_angle, true);

    vec3 supersampled = vec3(0.0);
    for (int sample_idx = 0; sample_idx < 4; sample_idx++) {
        vec2 subpixel_offset = vec2(sample_idx & 1, sample_idx >> 1) * 2.0 - 1.0;
        vec3 sub_ray = world_view_ray((pixel_center + 0.273 * subpixel_offset) * render_pixel_uv());
        supersampled += end_sky(sub_ray, pixel_angle, true);
    }
    return supersampled * 0.25;
#else
    return fogColor * fogColor * 0.42;
#endif
}
