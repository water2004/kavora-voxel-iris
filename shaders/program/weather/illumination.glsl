#include "/lib/environment/incident_sky.glsl"

vec3 particle_light(vec3 position, float distance_to_eye, vec3 lamps, vec4 seed, bool snow, float spin) {
    vec3 view = -position / distance_to_eye;
    vec3 skylight = diffuse_sky_light();
    vec3 beam = atmospheric_beam();
    vec3 incident = skylight + 0.23 * beam;
    if (flash_active()) {
        vec3 direction;
        incident += 0.55 * storm_irradiance(position, 1.0, direction);
    }
    if (snow) {
        float tilt = cos(spin);
        vec3 normal = vec3(cos(seed.z * 6.2831853) * tilt, sin(spin), sin(seed.z * 6.2831853) * tilt);
        float alignment = abs(dot(normal, safe_normalize(view + key_light_direction())));
        float sparkle = exp2(-52.0 * (1.0 - alignment));
        float facing = abs(dot(view, normal));
        // Thin ice gathers light from both faces. Use the sky's blue
        // channel to soften the cast of open shade on a white crystal.
        vec3 diffuse = mix(incident, vec3(peak(incident)), 0.4);
        vec3 frost = (2.0 + 0.83 * facing) * diffuse + 1.85 * lamps;
        return frost + sparkle * (5.4 * diffuse + 3.2 * beam + 4.0 * lamps);
    }
    vec3 reflected = 1.18 * incident + 1.68 * lamps;
    float detail = 1.0 - smoothstep(3.0, 8.0, distance_to_eye);
    if (detail > 0.0) {
        vec2 horizontal = view.xz * inversesqrt(max(0.0001, dot(view.xz, view.xz)));
        float elevation = mix(0.12, 0.92, seed.y);
        vec2 slope = mix(horizontal, vec2(-horizontal.y, horizontal.x), seed.z);
        vec3 sky_ray = safe_normalize(vec3(slope.x, elevation, slope.y));
        vec3 sky = environment_sample(sky_ray).rgb;
        float glint = exp2(-30.0 * (1.0 - saturate(dot(sky_ray, key_light_direction()))));
        reflected += detail * (0.55 * sky + 1.6 * glint * beam);
    }
    return reflected * mix(0.64, 1.31, seed.z);
}
