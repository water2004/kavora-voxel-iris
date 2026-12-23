#include "/lib/volume/fog.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/source.glsl"
#endif

// Applies the medium along the primary camera ray (lava, powder snow, underwater, or volumetric fog + aerial perspective).
vec3 cameraMedium(vec3 hdr_color, vec3 ray_dir, float ray_distance, bool hit_surface, float surface_sky_light) {
    if (isEyeInWater == 2) return mix(hdr_color, vec3(0.95, 0.097, 0.017), 1.0 - exp(-2.8 * ray_distance));
    if (isEyeInWater == 3) return mix(hdr_color, vec3(0.51, 0.64, 0.82), 1.0 - exp(-0.48 * ray_distance));

    vec4 froxel_fog = fogAt(uv, ray_distance);
    if (isEyeInWater == 1) {
        return froxel_fog.rgb + hdr_color * exp(-waterAttenuation(viewerClimate()) * ray_distance);
    }
#ifdef KV_OVERWORLD
    // Suppress outdoor aerial perspective and solar Mie halo inside enclosed caves.
    float outdoor_openness =
        smoothstep(0.02, 0.5, 0.5 * (float(eyeBrightnessSmooth.y) / 240.0 + surface_sky_light));
    if (hit_surface && outdoor_openness > 0.0) {
        vec3 distant_haze = beyondFroxels(airPerspective(hdr_color, ray_dir, ray_distance), ray_dir, ray_distance,
                                          cameraPosition.y, false);
        hdr_color = mix(hdr_color, distant_haze, outdoor_openness);
    }
#endif
    return froxel_fog.rgb + froxel_fog.a * hdr_color;
}
