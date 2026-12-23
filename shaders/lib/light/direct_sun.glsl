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
    float water_path = water_depth / underwater_direction.y;
    vec3 entry = camera_relative_position + underwater_direction * water_path;
    vec3 transmission = shadowAt(entry, light_direction, 1) * cloudShadow(entry)
                        * waterBeamThrough(light_direction, underwater_direction, water_path, water_extinction);
    vec3 voxel_position = cellSpace(camera_relative_position) + 0.025 * face_normal;
    if (worldContains(ivec3(floor(voxel_position)))) {
        float traced_path;
        vec3 detail =
            waterSunlight(voxel_position, light_direction, underwater_direction, water_extinction, traced_path);
        if (traced_path > 0.0) {
            float detail_weight = 1.0 - smoothstep(37.0, 53.0, length(camera_relative_position.xz));
            transmission = mix(transmission, detail, detail_weight);
            water_path = mix(water_path, traced_path, detail_weight);
        }
    }
    float footprint = render_pixel_span(length(camera_relative_position));
    transmission *= mix(1.0, causticGain(voxel_position, light_direction, underwater_direction, water_path),
                        1.0 - smoothstep(0.08, 0.35, footprint));
    return transmission;
}

SunLighting sunlight(Surface surface, int material_id, float scattering, float water_depth, Highlight highlight,
                     int shadow_samples) {
    vec3 camera_relative_position = surface.position;
    vec3 face_normal = surface.face_normal;
    vec3 light_direction = keyDir();
    vec3 beam = keyLight();
    bool leaves = isFoliage(material_id);
    bool submerged = water_depth > 0.0;
    vec3 shadow_normal = leaves ? light_direction : face_normal;
    float cosine = dot(face_normal, light_direction);
    vec3 direct = vec3(0.0);
    vec3 transmission = vec3(0.0);
    vec3 specular = vec3(0.0);
    if (submerged) {
        vec3 underwater_direction = refractedSun(light_direction);
        transmission = submerged_transmission(camera_relative_position, face_normal, light_direction,
                                              underwater_direction, water_depth);
        cosine = dot(face_normal, underwater_direction);
    } else if (surface.sky_access > 0.0 && (cosine > 0.0 || leaves)) {
        transmission = material_id == MAT_HAND ? vec3(1.0)
                                               : shadowAt(camera_relative_position, shadow_normal, shadow_samples)
                                                     * cloudShadow(camera_relative_position);
        transmission *= surface.height_visibility * smoothstep(0.0, 0.64, surface.sky_access);
        float shading = max(0.0, dot(highlight.normal, light_direction));
        // Apply the geometric horizon to specular and diffuse together.
        shading = min(shading, 2.0 * max(0.0, cosine));
        if (!leaves) cosine = shading;
        if (highlight.alpha2 > 0.0) {
            float angular_radius_squared = is_end ? 0.096 : SUN_RADIUS * SUN_RADIUS;
            specular = beam * transmission * shading * ggx(highlight, light_direction, angular_radius_squared);
        }
    }
    float response;
    if (material_id == MAT_FOLIAGE) {
        float blade = mix(0.42 + 0.52 * abs(cosine), 0.36 + 0.64 * max(0.0, light_direction.y), 0.6);
        response = blade * (cosine < 0.0 ? mix(0.65, 1.0, min(KV_LEAF_LIGHT, 1.0)) : 1.0);
    } else if (material_id == MAT_LEAVES) {
        response = (0.34 + 0.58 * abs(cosine)) * (cosine < 0.0 ? KV_LEAF_LIGHT : 1.0);
    } else {
        response = max(0.0, cosine);
    }
    direct = beam * transmission * response;
    float subsurface_scattering = max(scattering, material_id == MAT_FOLIAGE  ? 0.55 * KV_GRASS_SSS
                                                  : material_id == MAT_LEAVES ? 0.38 * KV_GRASS_SSS
                                                                              : 0.0);
    if (!submerged && subsurface_scattering > 0.0) {
        float forward = pow(saturate(dot(light_direction, -highlight.view)), 3.0);
        if (leaves) {
            float transmit = max(0.35, -dot(highlight.normal, light_direction));
            direct +=
                beam * transmission * subsurface_scattering * KV_LEAF_LIGHT * transmit * (0.32 + 0.58 * forward);
        } else if (dot(highlight.normal, light_direction) < 0.0) {
            vec3 exit_position = camera_relative_position - face_normal * 1.025;
            vec3 visibility = shadowAt(exit_position, -face_normal, 1) * cloudShadow(exit_position);
            direct += beam * visibility * subsurface_scattering * max(0.0, -dot(highlight.normal, light_direction))
                      * (0.36 + 0.52 * forward);
        }
    }
    return SunLighting(direct, specular, transmission);
}
