#include "/lib/environment/incident_sky.glsl"

vec3 reflected_sky(vec3 ray_direction, float slope_deviation, vec2 pixel_center) {
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec4 sky_sample = environment_sample(ray_direction);
    vec3 solar = world_sun_direction();
    if (dot(ray_direction, solar) < 0.93) return sky_sample.rgb + sky_sample.a * celestial_discs(ray_direction, solar);
    // Integrate the same finite disc seen in the sky over the band of
    // unresolved slopes. The reflected sun is included exactly once.
    vec3 tangent = normalize(cross(solar, vec3(0.0, 0.0, 1.0)));
    vec2 offset = abs(vec2(dot(ray_direction, tangent), dot(ray_direction, cross(solar, tangent))));
    vec2 width = max(0.5 * render_pixel_uv(), 2.5 * slope_deviation * vec2(1.0, max(0.53, abs(solar.y))));
    vec2 disc_coverage =
        smoothstep(-width, width, offset + SUN_RADIUS) - smoothstep(-width, width, offset - SUN_RADIUS);
    return sky_sample.rgb + sky_sample.a * solar_disc() * (disc_coverage.x * disc_coverage.y);
#elif defined(KV_END)
    return environment_sample(ray_direction).rgb;
#else
    return sky_radiance_for_pixel(ray_direction, pixel_center);
#endif
}
