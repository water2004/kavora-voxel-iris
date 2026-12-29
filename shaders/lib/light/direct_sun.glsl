// Receiver position, hit BRDF and normal are shared by primary and
// secondary queries. Only the visibility budget differs for reflections.
struct SunLighting {
    vec3 diffuse;
    vec3 specular;
    vec3 transmission;
};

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

SunLighting sunlight(Surface surface, int material_id, float scattering, SolarVisibility visibility, Highlight highlight) {
    vec3 camera_relative_position = surface.position;
    vec3 face_normal = surface.face_normal;
    vec3 light_direction = keyDir();
    vec3 beam = keyLight();
    bool leaves = is_foliage(material_id);
    float cosine = dot(face_normal, light_direction);
    vec3 transmission = visibility.transmission;
    float canopy_light = visibility.canopy;
    vec3 specular = vec3(0.0);
    if (visibility.submerged) {
        cosine = dot(face_normal, refracted_sun_direction(light_direction));
    } else if (cosine > 0.0 || leaves) {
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
    if (visibility.submerged) return SunLighting(direct, specular, transmission);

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
        vec3 back_visibility = solar_visibility(exit_position, -face_normal, surface.sky_access) * cloudShadow(exit_position);
        direct += beam * back_visibility * scattering * max(0.0, -dot(highlight.normal, light_direction))
                  * (0.36 + 0.52 * forward);
    }
    return SunLighting(direct, specular, transmission);
}
