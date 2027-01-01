#include "/lib/surface/emission.glsl"
#include "/lib/surface/finish.glsl"
#include "/lib/surface/wetness.glsl"
#include "/lib/world/directory.glsl"
#include "/lib/water/medium.glsl"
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
    float depression;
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
    float puddle;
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
    if (source.id == MAT_ENTITY) return actor_emission_scale * source.emission_level * albedo;
    if (source.emissive_coverage > 0.0) return vec3(0.0);

    return default_emission_gain(source.id, albedo, source.emission_level) * albedo;
}

// LabPBR quotes dielectric F0 in air. The built-in alloys also retain a
// dielectric fraction. Their conductor component has no recoverable IOR.
float submerged_reflectance(float in_air) {
    if (in_air <= 0.0) return 0.0;
    const float water_amplitude = (1.0 - WATER_ETA) / (1.0 + WATER_ETA);
    float amplitude = sqrt(in_air);
    float relative = (amplitude - water_amplitude) / (1.0 - amplitude * water_amplitude);
    return relative * relative;
}

// Iris smooths the world's precipitation intensity, including snowfall.
// A local observation takes precedence over the viewer's biome even
// after the rain stops. Secondary rays use the same world coordinates.
uniform float kvRainClimate;

float rain_film(vec3 position, float sky_access, float face_up) {
    float film = potential_film(sky_access, face_up);
    if (film <= 0.0) return 0.0;

    ivec2 column = ivec2(floor(camera_to_grid(position).xz));
    if (all(lessThan(uvec2(column), uvec2(voxel_extent.xz)))) {
        uint exposure = rain_exposure[rain_exposure_index(column)];
        if (exposure != unobserved_column) return exposure == rainy_column ? saturate(film) : 0.0;
    }
    return saturate(film * kvRainClimate);
}

SurfaceMaterial evaluate_material(Surface surface, MaterialSample source, bool submerged) {
    vec3 albedo = source.base_color * source.base_color;
    SurfaceFinish finish = default_finish(source.id, albedo);
    vec4 specular = source.specular_map;
    bool mapped = has_specular_map(specular);
    if (mapped) {
        uint reflectance_code = uint(round(specular.g * 255.0));
        bool metal = reflectance_code >= lab_pbr_first_metal;
        if (metal) {
            finish.f0 = metal_reflectance(reflectance_code, albedo);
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
    float wet_film = submerged ? 0.0 : rain_film(surface.position, surface.sky_access, surface.face_normal.y);
    if (submerged && finish.metallic < 1.0) {
        float in_air = finish.metallic > 0.0 ? 0.043 : finish.f0.x;
        finish.f0 += (submerged_reflectance(in_air) - in_air) * (1.0 - finish.metallic);
    }
    albedo *= 1.0 - 0.46 * wet_film * finish.porosity;
    // Wet stone darkens even where it protrudes through the film. Absorbent
    // surfaces hold less standing water, but a filled recess reflects like
    // water regardless of the material lining its bottom.
    float retention = 1.0 - 0.7 * finish.porosity;
    float puddle = 0.0;
    if (can_pool(source.id, surface.face_normal.y, wet_film)) {
        float fill = surface.depression + 0.005 * wet_film * retention;
        // Direct highlights and reflected rays must use the same stored coverage.
        puddle = round(255.0 * wet_film * smoothstep(-0.006, 0.009, fill)) / 255.0;
    }
    float smoothing = mix(0.74 * wet_film * retention, 1.0, puddle);
    finish.roughness = mix(finish.roughness, 0.08, smoothing);
    float scattering = max(0.0, (specular.b * 255.0 - 65.0) / 190.0);
    return SurfaceMaterial(finish, albedo, surface_emission(source, albedo), wet_film, puddle, scattering, mapped);
}
