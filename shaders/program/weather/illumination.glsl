#include "/lib/environment/incident_sky.glsl"

// The same lamp field illuminates the fog and water. Interpolate across
// cell boundaries for nearby drops. Distant particles cover a fraction
// of a pixel and need only the local mean.
vec3 particle_light(vec3 position, float distance_to_eye, vec4 seed, bool snow, float spin) {
    vec3 view = -position / distance_to_eye;
    vec3 skylight = skyIrradiance();
    vec3 beam = atmosphericBeam();
    vec3 lamps = distance_to_eye < 5.0 ? interpolated_lamp_flux(position)
                                      : mean_lamp_radiance(ivec3(floor(camera_to_grid(position))));
    lamps *= KV_LAMPS;
    vec3 incident = skylight + 0.23 * beam;
    if (flash_active()) {
        vec3 direction;
        incident += 0.55 * storm_irradiance(position, 1.0, direction);
    }
    if (snow) {
        float tilt = cos(spin);
        vec3 normal = vec3(cos(seed.z * 6.2831853) * tilt, sin(spin), sin(seed.z * 6.2831853) * tilt);
        float alignment = abs(dot(normal, safeUnit(view + keyDir())));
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
        vec3 sky_ray = safeUnit(vec3(slope.x, elevation, slope.y));
        vec3 sky = environment_sample(sky_ray).rgb;
        float glint = exp2(-30.0 * (1.0 - saturate(dot(sky_ray, keyDir()))));
        reflected += detail * (0.55 * sky + 1.6 * glint * beam);
    }
    return reflected * mix(0.64, 1.31, seed.z);
}
