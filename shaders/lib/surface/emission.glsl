#ifndef VOXEL_EMISSION
#define VOXEL_EMISSION
#include "/lib/core/math.glsl"
#include "/lib/surface/emitter_material.glsl"

// Scales how strongly a light source illuminates surrounding blocks based on its normalized glow level (0..1).
// Dim decorative blocks (level <= 7) stay mostly self-lit. Torches and lamps (level >= 10) emit full light.
float lamp_level_gain(float normalized_level) {
    return 0.035 + 0.965 * smoothstep(7.0 / 15.0, 10.0 / 15.0, normalized_level);
}

// Effective half-widths of a compact filament and a whole block face.
const float filament_radius = 0.083;
const float panel_radius = 0.46;
// Added to squared distance in the falloff denominator. The history
// response to a moving hand uses the same finite source width.
const float filament_spread_squared = 0.38;

// Smooth handoff radius between per-lamp direct shading (near) and the coarse voxel light field (far).
const float NEAR_LAMP_RADIUS = 4.0;
float near_lamp_weight(float dist_squared) {
    float max_dist_sq = NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;
    return 1.0 - smoothstep(0.25 * max_dist_sq, max_dist_sq, dist_squared);
}

// Physical inverse-square falloff with smooth zero cutoff at LAMP_RADIUS.
// Scale near-field spread with luminous area, independently of occlusion.
const float LAMP_RADIUS = 14.0;
float lamp_reach(float normalized_level) {
    return min(LAMP_RADIUS, 4.0 + normalized_level * 15.0);
}

float lamp_spread_squared(float radius) {
    const float small_area = filament_radius * filament_radius;
    const float area_range = panel_radius * panel_radius - small_area;
    return mix(filament_spread_squared, 1.82, (radius * radius - small_area) / area_range);
}

float lamp_power(float normalized_level) {
    return 5.8 * normalized_level * normalized_level * sqrt(normalized_level) * lamp_level_gain(normalized_level);
}

float lamp_intensity(float normalized_level, float dist_squared, float radius) {
    float reach_radius = lamp_reach(normalized_level);
    float edge_fade = max(0.0, 1.0 - dist_squared / (reach_radius * reach_radius));
    return lamp_power(normalized_level) * edge_fade * edge_fade / (dist_squared + lamp_spread_squared(radius));
}

// Compare peak irradiance at the edge of the near query with a full
// lamp two such radii away. Only the dim tail can be combined into
// the diffuse field. A bright source keeps its entire projected shadow.
float extended_share(float normalized_level, float radius, vec3 tint) {
    const float edge_squared = NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;
    float reference = lamp_intensity(1.0, 4.0 * edge_squared, panel_radius);
    float incident = peak(tint) * lamp_intensity(normalized_level, edge_squared, radius);
    return smoothstep(reference, 2.0 * reference, incident);
}

// Compensates self-luminous surface brightness by the glowing area fraction of the texture:
// small glowing filaments (low area ratio) appear brighter per pixel than full glowing blocks.
float emission_area_gain(float glowing_area_ratio) {
    // A luminous texel without a measured area is still awaiting inspection.
    // Keep its authored value until we know it is a small filament.
    if (glowing_area_ratio <= 0.0) return 1.0;
    return 5.0 / (1.0 + 4.0 * glowing_area_ratio);
}

// Without a texture mask, a lamp and its item use the same luminous
// texels. Keep the handle of a torch and the frame of a lantern dark.
float default_emission_gain(int material_id, vec3 albedo, float normalized_level) {
    float mask = default_emission_mask(material_id);
    if (mask > 0.0) return 5.0 * mask;
    float brightest_channel = peak(albedo);
    float glow_coverage = is_panel_light(material_id) ? 1.0 : smoothstep(0.07, 0.49, brightest_channel);
    return normalized_level * normalized_level * glow_coverage * (0.38 + 0.46 * brightest_channel);
}

// The brightest actor material is an emissive armor trim. Encode
// other items relative to it in the G-buffer's four emission bits.
const float actor_emission_scale = 1.25;

// Green has the strongest contrast between the bright crust and the deep red lava.
vec3 molten(vec3 base_color) {
    float green = base_color.g;
    float hot_crust = saturate((green - 0.082) * 4.1);
    return KV_EMISSION
           * vec3(1.38 + 4.95 * green, 0.052 + 1.94 * green + 0.88 * hot_crust,
                  0.016 + 0.165 * green + 0.48 * hot_crust * hot_crust);
}
#endif
