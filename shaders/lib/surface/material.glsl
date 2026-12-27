#include "/lib/surface/finish.glsl"
#include "/lib/surface/lab_pbr.glsl"

// The rasterizer and the voxel tracer supply the same inputs. Normals
// use world axes. Positions are in blocks relative to the current camera.
struct Surface {
    vec3 position;
    vec3 face_normal;
    vec3 shading_normal;
    float material_ao;
    float corner_visibility;
    float height_visibility;
    float sky_access;
    float block_light;
};

// Base color is still encoded. The specular map stores material data,
// not display colors. Only the base color needs conversion to linear light.
struct MaterialSample {
    int id;
    vec3 base_color;
    vec4 specular_map;
    float emission_level;
    float emissive_coverage;
};

struct SurfaceMaterial {
    SurfaceFinish finish;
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
        return emission_area_gain(source.emissive_coverage) * (alpha * lab_pbr_emission_scale) * albedo;
    if (source.emission_level <= 0.0) return vec3(0.0);
    if (source.id == MAT_ENTITY) return 1.25 * albedo;
    if (source.emissive_coverage > 0.0) return vec3(0.0);

    float mask = default_emission_mask(source.id);
    if (mask > 0.0) return 5.0 * mask * albedo;
    return unmasked_emission(albedo, source.emission_level, is_panel_light(source.id));
}

SurfaceMaterial evaluate_material(Surface surface, MaterialSample source) {
    vec3 albedo = source.base_color * source.base_color;
    SurfaceFinish finish = default_finish(source.id, albedo);
    vec4 specular = source.specular_map;
    bool mapped = has_specular_map(specular);
    if (mapped) {
        uint reflectance_code = uint(round(specular.g * 255.0));
        bool metal = reflectance_code >= lab_pbr_first_metal;
        if (metal) {
            finish.f0 = metalF0(reflectance_code, albedo);
        } else if (reflectance_code == 0u && specular.r > 0.0) {
            // A smoothness-only map preserves a dielectric default, but the
            // default metal tint cannot serve as dielectric reflectance.
            if (finish.metallic > 0.0) finish.f0 = vec3(0.041);
        } else {
            finish.f0 = vec3(specular.g);
        }
        finish.metallic = float(metal);
        finish.roughness = 1.0 - specular.r;
        // Blue bytes 0..64 encode porosity. The rest encode scattering.
        finish.porosity = specular.b <= 0.251 ? specular.b * 3.984 : 0.0;
    } else if (source.id == MAT_POLISHED_STONE || source.id == MAT_WOOD
               || source.id == MAT_GLAZED_TILE || source.id == MAT_OBSIDIAN) {
        float grain = smoothstep(0.09, 0.48, luminance(albedo)) - 0.5;
        finish.roughness -= 0.10 * grain;
    }
    finish.roughness = saturate(KV_ROUGHNESS * finish.roughness);

    // Wetting affects both reflected and emitted colour. Evaluate emission last.
    float wet_film = saturate(wetness * KV_WET * smoothstep(0.8, 0.99, surface.sky_access)
                              * max(0.0, surface.face_normal.y));
    albedo *= 1.0 - 0.46 * wet_film * finish.porosity;
    finish.roughness = mix(finish.roughness, 0.08, wet_film * (1.0 - 0.7 * finish.porosity));
    float scattering = max(0.0, (specular.b * 255.0 - 65.0) / 190.0);
    return SurfaceMaterial(finish, albedo, surface_emission(source, albedo), wet_film, scattering, mapped);
}
