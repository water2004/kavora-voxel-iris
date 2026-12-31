#include "/lib/volume/fog.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/source.glsl"

vec3 outdoor_haze(vec3 hdr_color, vec3 ray_dir, float ray_distance, float surface_sky_light) {
    // Suppress outdoor aerial perspective and solar Mie halo inside enclosed caves.
    float outdoor_openness =
        smoothstep(0.02, 0.5, 0.5 * (float(eyeBrightnessSmooth.y) / 240.0 + surface_sky_light));
    if (outdoor_openness > 0.0) {
        vec3 distant_haze = apply_distant_haze(apply_aerial_perspective(hdr_color, ray_dir, ray_distance), ray_dir, ray_distance,
                                          cameraPosition.y, false);
        hdr_color = mix(hdr_color, distant_haze, outdoor_openness);
    }
    return hdr_color;
}
#endif

// An integral to the pane is a prefix of every ray through it. Its
// in-scattering belongs to this frame, even when the background moves.
vec3 window_medium(vec3 radiance, vec3 ray, float front, float end, bool sky, float sky_access,
                   vec4 prefix, out vec3 scatter) {
    scatter = vec3(0.0);
    if (end <= front) return radiance;
    vec4 total = fogAt(uv, end);
#ifdef KV_OVERWORLD
    if (!sky) radiance = outdoor_haze(radiance, ray, end - front, sky_access);
#endif
    float reciprocal = 1.0 / max(prefix.a, 0.001);
    scatter = max(vec3(0.0), total.rgb - prefix.rgb) * reciprocal;
    return radiance * (total.a * reciprocal);
}

// Surface attenuation follows the surface through TAA. Air in-scattering
// is supplied separately after reconstruction.
vec3 camera_medium(vec3 hdr_color, vec3 ray_dir, float ray_distance, bool hit_surface, float surface_sky_light,
                   vec4 froxel_fog) {
    if (isEyeInWater == 2) return mix(hdr_color, vec3(0.95, 0.097, 0.017), 1.0 - exp(-2.8 * ray_distance));
    if (isEyeInWater == 3) return mix(hdr_color, vec3(0.51, 0.64, 0.82), 1.0 - exp(-0.48 * ray_distance));

    if (isEyeInWater == 1) {
        return froxel_fog.rgb + hdr_color * exp(-biome_water_extinction(viewer_climate()) * ray_distance);
    }
#ifdef KV_OVERWORLD
    if (hit_surface) hdr_color = outdoor_haze(hdr_color, ray_dir, ray_distance, surface_sky_light);
#endif
    return froxel_fog.a * hdr_color;
}
