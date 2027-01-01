#include "/lib/volume/fog.glsl"
#ifdef KV_OVERWORLD
#include "/lib/sky/aerial_perspective.glsl"

// The forward scattering lobe follows the illuminated air in front of a
// receiver. A wall facing the sun can still have a shadowed view segment.
vec3 aerial_beam_visibility(vec3 ray, float start, float end, float sky_access) {
    vec3 direction = key_light_direction();
    float alignment = dot(ray, direction);
    // Match the forward cone used by the local fog lighting.
    float forward_weight = smoothstep(0.55, 0.8, abs(alignment));
    if (forward_weight == 0.0) return vec3(1.0);
    if (alignment < 0.0) {
        float visible = both_discs_visible(direction.y) ? horizon_beam_visibility(sky_access) : 0.0;
        return vec3(mix(1.0, visible, forward_weight));
    }
    vec3 visibility = vec3(0.0);
    const int samples = 4;
    for (int i = 0; i < samples; ++i) {
        float distance_to_eye = mix(start, end, (float(i) + 0.5) / float(samples));
        visibility += solar_visibility(ray * distance_to_eye, direction, sky_access);
    }
    return mix(vec3(1.0), visibility / float(samples), forward_weight);
}

vec3 outdoor_haze(vec3 hdr_color, vec3 ray_dir, float start, float end, float surface_sky_light) {
    float outdoor_openness = smoothstep(0.02, 0.5, 0.5 * (eye_sky_access() + surface_sky_light));
    if (outdoor_openness > 0.0) {
        float ray_distance = end - start;
        vec3 visibility = aerial_beam_visibility(ray_dir, start, end, surface_sky_light);
        vec3 air = apply_aerial_perspective(hdr_color, ray_dir, ray_distance, visibility);
        vec3 distant_haze = apply_distant_haze(air, ray_dir, ray_distance, cameraPosition.y, false, visibility);
        hdr_color = mix(hdr_color, distant_haze, outdoor_openness);
    }
    return hdr_color;
}
#endif

// An integral to the pane is a prefix of every ray through it. Its
// in-scattering belongs to this frame, even when the background moves.
void apply_window_medium(inout ViewLight light, vec3 ray, float front, float end, bool sky,
                         float sky_access, vec4 prefix) {
    light.scatter = vec3(0.0);
    if (end <= front) return;
    vec4 total = sample_fog(uv, end);
#ifdef KV_OVERWORLD
    if (!sky) light.radiance = outdoor_haze(light.radiance, ray, front, end, sky_access);
#endif
    float reciprocal = 1.0 / max(prefix.a, 0.001);
    light.scatter = max(vec3(0.0), total.rgb - prefix.rgb) * reciprocal;
    light.radiance *= total.a * reciprocal;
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
    if (hit_surface) hdr_color = outdoor_haze(hdr_color, ray_dir, 0.0, ray_distance, surface_sky_light);
#endif
    return froxel_fog.a * hdr_color;
}
