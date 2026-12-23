#ifdef KV_END
#include "/lib/sky/void.glsl"
#else
#include "/lib/sky/galaxy.glsl"
#endif

#ifdef KV_OVERWORLD
#include "/lib/sky/moon.glsl"
#include "/lib/sky/aurora.glsl"

// Visible solar disc brightness attenuated by rain.
vec3 solarDisc() {
    return (56.0 / AIR_PI) * airLight(0) * (1.0 - rainStrength);
}

// Draws the crisp sun square or shaded moon disc when the view ray aligns with the sun/moon axis.
vec3 skyDiscs(vec3 ray_dir, vec3 sun_dir) {
    float cos_angle = dot(ray_dir, sun_dir);
    if (abs(cos_angle) < 0.9985) return vec3(0.0);

    vec3 disc_right = normalize(cross(sun_dir, abs(sun_dir.z) < 0.98 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
    vec2 disc_uv = vec2(dot(disc_right, ray_dir), dot(cross(sun_dir, disc_right), ray_dir));
    float sun_square_mask = 1.0 - smoothstep(0.025, 0.028, max(abs(disc_uv.x), abs(disc_uv.y)));

    float pixel_angle = 2.0 * length(gbufferProjectionInverse[1].xyz) / renderSize().y;
    vec3 moon_radiance = airLight(1) / vec3(0.157, 0.244, 0.322) * (1.0 - rainStrength);
    float horizon_cos = tangentMu(airHeight());
    vec3 body_color = cos_angle > 0.0 ? solarDisc() * sun_square_mask
                                      : moon_radiance * lunarDisc(disc_uv / 0.033, moonPhase, pixel_angle / 0.033);
    return body_color * smoothstep(horizon_cos - 0.004, horizon_cos + 0.004, ray_dir.y);
}
#endif

// Evaluates total sky radiance along world-space unit direction ray_dir for the active dimension:
//   Overworld: physical atmosphere + sun/moon discs + Milky Way & stars + procedural aurora
//   End:       black-hole accretion disk & void sky (4x supersampled near sharp limbs)
//   Nether:    ambient cavern fog color
vec3 skyRadiance(vec3 ray_dir) {
#ifdef KV_OVERWORLD
    vec3 sun_dir = sunDir();
    vec3 radiance = skyAir(ray_dir, sun_dir, rainStrength);
    radiance += skyDiscs(ray_dir, sun_dir);
    float star_visibility = stellarVisibility(ray_dir);
    if (star_visibility > 0.0) {
        vec3 galactic_dir = galacticDirection(ray_dir);
        float pixel_angle = 2.0 * length(gbufferProjectionInverse[1].xyz) / renderSize().y;
        radiance += (milkyWay(galactic_dir, pixel_angle) + KV_STARS * foregroundStars(galactic_dir, pixel_angle))
                    * star_visibility;
    }
    radiance += auroraRadiance(ray_dir);
    return radiance;
#elif defined(KV_END)
    float pixel_angle = 2.0 * length(gbufferProjectionInverse[1].xyz) / renderSize().y;
    vec3 planet_center, planet_north;
    planetFrame(planet_center, planet_north);
    bool near_limb = abs(dot(ray_dir, planet_center) - sqrt(1.0 - RADIUS * RADIUS)) < 0.005;
    bool near_photon_ring = abs(dot(ray_dir, sunDir()) - cos(CRITICAL_ANGLE)) < 0.0015;
    bool near_disk_edge = abs(dot(ray_dir, planet_north)) < 0.026 && abs(dot(planet_center, planet_north)) < 0.07;
    if (!(near_limb || near_photon_ring || near_disk_edge)) return voidSky(ray_dir, pixel_angle, true);

    vec3 supersampled = vec3(0.0);
    for (int sample_idx = 0; sample_idx < 4; sample_idx++) {
        vec2 subpixel_offset = vec2(sample_idx & 1, sample_idx >> 1) * 2.0 - 1.0;
        vec3 sub_ray = worldRay((gl_FragCoord.xy + 0.273 * subpixel_offset) * pixelSize());
        supersampled += voidSky(sub_ray, pixel_angle, true);
    }
    return supersampled * 0.25;
#else
    return fogColor * fogColor * 0.42;
#endif
}
