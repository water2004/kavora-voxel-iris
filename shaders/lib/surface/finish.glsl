#ifndef KV_SURFACE_FINISH
#define KV_SURFACE_FINISH
#include "/lib/core/math.glsl"
#include "/lib/core/materials.glsl"

// Perceptual roughness, linear reflectance at normal incidence and porosity.
// These defaults apply to unannotated art, including missing LabPBR channels.
struct SurfaceFinish {
    vec3 f0;
    float roughness;
    float metallic;
    float porosity;
};

SurfaceFinish dielectric(float roughness, float reflectance, float porosity) {
    return SurfaceFinish(vec3(reflectance), roughness, 0.0, porosity);
}

SurfaceFinish conductor(vec3 albedo, vec3 color, float roughness, float mean_brightness, float metal, float porosity) {
    // The block texture supplies wear and oxidation without camera-dependent noise.
    float relief = clamp(luminance(albedo) / mean_brightness - 1.0, -0.7, 0.5);
    vec3 tint = min(vec3(0.998), mix(color, albedo, 0.51) * (1.0 + 0.31 * relief));
    return SurfaceFinish(mix(vec3(0.043), tint, metal), roughness - 0.11 * relief, metal, porosity);
}

SurfaceFinish default_finish(int id, vec3 albedo) {
    if (id == MAT_LEAVES) return dielectric(0.62, 0.030, 0.20);
    if (id == MAT_GRASS_BLOCK) return dielectric(0.88, 0.033, 0.80);
    if (id == MAT_TINTED_GLASS || id == MAT_CLEAR_GLASS) return dielectric(0.08, 0.041, 0.0);
    if (id == MAT_ICE) return dielectric(0.20, 0.018, 0.0);
    if (id == MAT_SNOW) return dielectric(0.78, 0.024, 0.65);
    if (id == MAT_SAND) return dielectric(0.94, 0.041, 1.0);
    if (id == MAT_FOLIAGE) return dielectric(0.70, 0.030, 0.32);
    if (id == MAT_POLISHED_STONE) return dielectric(0.375, 0.042, 0.10);
    if (id == MAT_WOOD) return dielectric(0.65, 0.036, 0.43);
    if (is_water_material(id)) return dielectric(0.06, 0.0204, 0.0);
    if (id == MAT_LAVA) return dielectric(0.46, 0.045, 0.0);
    if (id == MAT_ENTITY) return dielectric(0.73, 0.036, 0.36);
    if (id == MAT_SOIL) return dielectric(0.96, 0.033, 0.92);
    if (id == MAT_CLOTH) return dielectric(0.94, 0.034, 0.80);
    if (id == MAT_BARK) return dielectric(0.90, 0.034, 0.71);
    if (id == MAT_PATINA) return dielectric(0.74, 0.049, 0.37);
    if (id == MAT_CRYSTAL) return dielectric(0.21, 0.067, 0.01);
    if (id == MAT_GLAZED_TILE) return dielectric(0.22, 0.043, 0.03);
    if (id == MAT_OBSIDIAN) return dielectric(0.27, 0.052, 0.01);
    if (id == MAT_BRICK) return dielectric(0.81, 0.043, 0.67);
    if (id == MAT_CONCRETE) return dielectric(0.80, 0.041, 0.62);
    if (id == MAT_GEL) return dielectric(0.17, 0.029, 0.02);
    if (id == MAT_SANDSTONE) return dielectric(0.87, 0.044, 0.86);
    if (id == MAT_IRON) return conductor(albedo, vec3(0.56, 0.57, 0.58), 0.32, 0.68, 0.94, 0.0);
    if (id == MAT_GOLD) return conductor(albedo, vec3(0.98, 0.75, 0.34), 0.23, 0.66, 0.94, 0.0);
    if (id == MAT_COPPER) return conductor(albedo, vec3(0.94, 0.64, 0.54), 0.285, 0.28, 0.94, 0.0);
    if (id == MAT_EXPOSED_COPPER) return conductor(albedo, vec3(0.94, 0.64, 0.54), 0.49, 0.32, 0.48, 0.12);
    if (id == MAT_NETHERITE) return conductor(albedo, vec3(0.28, 0.25, 0.26), 0.395, 0.075, 0.94, 0.0);
    return dielectric(0.83, 0.041, 0.55);
}

vec3 film_fresnel(SurfaceFinish mat, float film) {
    return mix(mat.f0, vec3(0.0204), film * (1.0 - mat.metallic));
}

#endif
