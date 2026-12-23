// The rasterizer and the voxel tracer supply the same inputs. Normals
// use world axes. Positions are in blocks relative to the current camera.
struct Surface {
    vec3 position;
    vec3 face_normal;
    vec3 shading_normal;
    float ambient_occlusion;
    float height_visibility;
    float sky_access;
    float block_light;
};

// Texture values are still encoded here. Only evaluate_material converts
// them to linear light and applies the wet surface response.
struct MaterialSample {
    int id;
    vec3 base_color;
    vec4 specular_map;
    float emission_level;
    float emissive_coverage;
};

struct SurfaceMaterial {
    DryMaterial finish;
    vec3 albedo;
    vec3 emission;
    float wet_film;
    float scattering;
    bool has_specular_map;
};

// A mask controls how bright the visible surface looks. The light cast
// onto nearby blocks comes from the independent world-space light field.
vec3 surface_emission(MaterialSample source, vec3 albedo) {
    float alpha = source.specular_map.a;
    if (alpha > 0.0 && alpha < 0.999)
        return maskGain(source.emissive_coverage) * (alpha * (255.0 / 254.0)) * albedo;
    if (source.emission_level <= 0.0) return vec3(0.0);
    if (source.id == MAT_ENTITY) return 1.25 * albedo;
    if (source.emissive_coverage > 0.0) return vec3(0.0);

    float mask = defaultMask(source.id);
    if (mask > 0.0) return 5.0 * mask * albedo;
    return luminousPaint(albedo, source.emission_level, panelLight(source.id));
}

SurfaceMaterial evaluate_material(Surface surface, MaterialSample source) {
    vec3 albedo = source.base_color * source.base_color;
    float wet_film;
    DryMaterial finish = finishAt(source.id, albedo, source.specular_map,
                                 surface.face_normal, surface.sky_access, wet_film);
    float scattering = max(0.0, (source.specular_map.b * 255.0 - 65.0) / 190.0);
    return SurfaceMaterial(finish, albedo, surface_emission(source, albedo),
                           wet_film, scattering, hasSpec(source.specular_map));
}
