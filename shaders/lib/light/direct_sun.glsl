// Receiver position, hit BRDF and normal are shared by primary and
// secondary queries. Only the visibility budget differs for reflections.
struct SunLighting {
    vec3 diffuse;
    vec3 specular;
    vec3 transmission;
};

// Refracted sunlight enters at the water surface. Outside the voxel
// window the vertical water depth supplies the flat-interface path.
vec3 submerged_transmission(vec3 camera_relative_position, vec3 face_normal, vec3 light_direction,
                            vec3 underwater_direction, float water_depth) {
    vec3 water_extinction = waterAttenuation(viewerClimate());
    float flat_path = water_depth / underwater_direction.y;
    float water_path = flat_path;
    vec3 voxel_position = cellSpace(camera_relative_position) + 0.025 * face_normal;
    float detail_weight = 1.0 - smoothstep(37.0, 53.0, length(camera_relative_position.xz));
    vec3 transmission = vec3(0.0);
    if (detail_weight > 0.0 && worldContains(ivec3(floor(voxel_position)))) {
        float traced_path;
        transmission =
            waterSunlight(voxel_position, light_direction, underwater_direction, water_extinction, traced_path);
        if (traced_path > 0.0)
            water_path = mix(water_path, traced_path, detail_weight);
        else
            detail_weight = 0.0;
    } else {
        detail_weight = 0.0;
    }
    // A valid near hit already sampled both shadow maps at the interface.
    if (detail_weight < 1.0) {
        vec3 entry = camera_relative_position + underwater_direction * flat_path;
        vec3 flat_beam = shadowAt(entry, light_direction, 1) * cloudShadow(entry)
                         * waterBeamThrough(light_direction, underwater_direction, flat_path, water_extinction);
        transmission = mix(flat_beam, transmission, detail_weight);
    }
    float footprint = render_pixel_span(length(camera_relative_position));
    if (footprint < 0.35)
        transmission *= mix(1.0, causticGain(voxel_position, light_direction, underwater_direction, water_path),
                            1.0 - smoothstep(0.08, 0.35, footprint));
    return transmission;
}

// A crossed blade represents a tuft, a leaf face represents one side
// of a crown. Keep the orientation of the latter for sunlit silhouettes.
float foliage_response(int material_id, float cosine, float sun_height) {
    float backlight = saturate(-cosine);
    float wrap = 0.09 + 0.91 * max(0.0, cosine) + 0.12 * backlight;
    if (material_id == MAT_FOLIAGE) {
        float blade = 0.20 + 0.80 * saturate(sun_height);
        wrap = mix(wrap, blade, 0.49);
    }
    return wrap * mix(1.0, KV_LEAF_LIGHT, backlight);
}

// The distant renderer writes camera depth but has no shadow pass.
// Use visible terrain to complete missing occlusion as the last loaded
// sections and the light projection run out, even when looking down.
float distant_sun_visibility(Surface surface, vec3 shadow_normal, vec3 light_direction, float coverage) {
    float range = length(surface.position);
    float fallback_weight = max(1.0 - coverage, smoothstep(0.58 * far, far, range));
    if (fallback_weight <= 0.0) return 1.0;

    float pixel_width = render_pixel_span(range);
    vec3 origin = surface.position + shadow_normal * max(0.04, 0.72 * pixel_width);
    ScreenHit blocker;
    float occlusion = screenRay(origin, light_direction, range, sunlight_trace, false, blocker);
    float sky_visibility = smoothstep(0.58, 1.0, surface.sky_access);
    return mix(1.0, sky_visibility * (1.0 - occlusion), fallback_weight);
}

SunLighting sunlight(Surface surface, int material_id, float scattering, float water_depth, Highlight highlight,
                     bool secondary) {
    vec3 camera_relative_position = surface.position;
    vec3 face_normal = surface.face_normal;
    vec3 light_direction = keyDir();
    vec3 beam = keyLight();
    bool leaves = isFoliage(material_id);
    bool submerged = water_depth > 0.0;
    vec3 shadow_normal = leaves ? light_direction : face_normal;
    float cosine = dot(face_normal, light_direction);
    float canopy_light = 0.0;
    vec3 transmission = vec3(0.0);
    vec3 specular = vec3(0.0);
    if (submerged) {
        vec3 underwater_direction = refractedSun(light_direction);
        transmission = submerged_transmission(camera_relative_position, face_normal, light_direction,
                                              underwater_direction, water_depth);
        cosine = dot(face_normal, underwater_direction);
    } else if (surface.sky_access > 0.0 && (cosine > 0.0 || leaves)) {
        float openness = surface.height_visibility * smoothstep(0.0, 0.64, surface.sky_access);
        if (material_id == MAT_HAND) {
            transmission = vec3(openness);
        } else {
            SunShadow shadow = sample_sun_shadow(camera_relative_position, shadow_normal, secondary ? 1 : KV_SHADOW_TAPS);
            float incident = openness * cloudShadow(camera_relative_position);
            transmission = incident * mix(vec3(1.0), shadow.beam, shadow.coverage);
            if (is_overworld && !secondary && peak(transmission) > 0.0)
                transmission *= distant_sun_visibility(surface, shadow_normal, light_direction, shadow.coverage);
            canopy_light = incident * shadow.coverage * shadow.canopy;
        }
        float shading = max(0.0, dot(highlight.normal, light_direction));
        // Apply the geometric horizon to specular and diffuse together.
        shading = min(shading, 2.0 * max(0.0, cosine));
        if (!leaves) cosine = shading;
        if (highlight.alpha2 > 0.0) {
            float angular_radius_squared = is_end ? 0.096 : SUN_RADIUS * SUN_RADIUS;
            specular = beam * transmission * shading * ggx(highlight, light_direction, angular_radius_squared);
        }
    }
    float response = leaves ? foliage_response(material_id, cosine, light_direction.y) : max(0.0, cosine);
    vec3 direct = beam * transmission * response;
    if (submerged) return SunLighting(direct, specular, transmission);

    float forward = pow(saturate(dot(light_direction, -highlight.view)), 3.0);
    if (leaves) {
        float leaf_scattering = max(scattering, (material_id == MAT_FOLIAGE ? 0.52 : 0.39) * KV_GRASS_SSS);
        // A bright rim appears looking toward the light through the leaf.
        // Scattered light from other leaves carries no sharp specular image.
        float backlight = saturate(0.5 - 0.5 * dot(highlight.normal, light_direction));
        float through_leaf = leaf_scattering * backlight * (0.24 + 0.74 * forward);
        vec3 intercepted = transmission * through_leaf + canopy_light * (0.052 + 0.16 * through_leaf);
        direct += beam * intercepted * KV_LEAF_LIGHT;
    } else if (scattering > 0.0 && dot(highlight.normal, light_direction) < 0.0) {
        vec3 exit_position = camera_relative_position - face_normal * 1.025;
        vec3 visibility = shadowAt(exit_position, -face_normal, 1) * cloudShadow(exit_position);
        direct += beam * visibility * scattering * max(0.0, -dot(highlight.normal, light_direction))
                  * (0.36 + 0.52 * forward);
    }
    return SunLighting(direct, specular, transmission);
}
