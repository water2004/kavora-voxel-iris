#ifndef KV_SKY_AIR
#define KV_SKY_AIR
#include "/lib/sky/air_model.glsl"

// Precomputed sky-view LUT (azimuth x elevation) plus row-0 atmospheric light probes (sun/moon/zenith/horizon).
uniform sampler2D skyView;

// Reads one of the precomputed atmospheric light probes stored in row 0 of skyView.
vec3 airLight(int probe_index) {
    return texelFetch(skyView, ivec2(probe_index, 0), 0).rgb;
}

// Samples atmospheric sky radiance along world-space unit direction ray_dir,
// including humid lower-atmosphere haze when looking below the horizon.
vec3 skyAir(vec3 ray_dir, vec3 sun_dir, float rain_amount) {
    float cos_azimuth = dot(ray_dir.xz, sun_dir.xz)
                        * inversesqrt(max(1e-14, dot(ray_dir.xz, ray_dir.xz) * dot(sun_dir.xz, sun_dir.xz)));
    float azimuth_frac = acos(clamp(cos_azimuth, -1.0, 1.0)) / AIR_PI;
    float altitude_km = airHeight();
    float horizon_cos = tangentMu(altitude_km);
    vec2 lut_size = textureSize(skyView, 0);

    float lut_x = 0.5 + azimuth_frac * (lut_size.x - 1.0);
    float lut_y = 17.5 + (lut_size.y - 18.0) * skyRow(ray_dir.y, horizon_cos);
    vec3 sky_color = textureLod(skyView, vec2(lut_x, lut_y) / lut_size, 0.0).rgb;

    if (ray_dir.y < horizon_cos) {
        float down_y = 17.5 - 16.0 * sqrt((horizon_cos - ray_dir.y) / (1.0 + horizon_cos));
        vec3 ground_bounce = textureLod(skyView, vec2(lut_x, down_y) / lut_size, 0.0).rgb;
        // Below the skyline the sky-view LUT includes the ground return.
        // Scattering over the unresolved terrain approaches the horizon
        // colour along shallow rays. Keep the sky gradient at high altitude.
        float vertical_depth = (0.28 + 0.46 * rain_amount) * (1.0 - exp(-altitude_km / 0.145));
        float haze_opacity = 1.0 - exp(-vertical_depth / max(0.023, -ray_dir.y));
        vec3 sky_irradiance = airLight(6);
        vec3 haze_color = mix(sky_color, sky_irradiance, 0.48 * smoothstep(0.02, 0.60, -ray_dir.y));
        ground_bounce = mix(ground_bounce, haze_color, haze_opacity);
        sky_color = mix(sky_color, ground_bounce, smoothstep(0.0, 0.085, horizon_cos - ray_dir.y));
    }
    return sky_color;
}
#endif
