#ifndef VOXEL_EMISSION
#define VOXEL_EMISSION

// Scales how strongly a light source illuminates surrounding blocks based on its normalized glow level (0..1).
// Dim decorative blocks (level <= 7) stay mostly self-lit; bright torches/lamps (level >= 10) emit full light.
float lampGain(float normalized_level) {
    return 0.035 + 0.965 * smoothstep(7.0 / 15.0, 10.0 / 15.0, normalized_level);
}

// Vertical center offset for raised emitters (e.g. type 7 = torches).
float emitterRise(uint emitter_type) {
    return emitter_type == KV_THIN ? 0.15 : 0.0;
}

// Returns the 3D light emission center inside a voxel cell.
vec3 lampCenter(ivec3 voxel_cell, uint emitter_type) {
    return vec3(voxel_cell) + vec3(0.5, 0.5 + emitterRise(emitter_type), 0.5);
}

// Smooth handoff radius between per-lamp direct shading (near) and the coarse voxel light field (far).
const float NEAR_LAMP_RADIUS = 4.0;
float nearLampWeight(float dist_squared) {
    float max_dist_sq = NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;
    return 1.0 - smoothstep(0.25 * max_dist_sq, max_dist_sq, dist_squared);
}

// Physical inverse-square falloff with smooth zero cutoff at LAMP_RADIUS.
// full_block = true uses a larger spread term so full glowing blocks (glowstone, sea lantern) don't blow out adjacent faces.
const float LAMP_RADIUS = 14.0;
float lamp_reach(float normalized_level) {
    return min(LAMP_RADIUS, 4.0 + normalized_level * 15.0);
}

float lampIntensity(float normalized_level, float dist_squared, bool full_block) {
    float reach_radius = lamp_reach(normalized_level);
    float edge_fade = max(0.0, 1.0 - dist_squared / (reach_radius * reach_radius));
    float area_spread = full_block ? 1.82 : 0.38;
    return 5.8 * normalized_level * normalized_level * sqrt(normalized_level) * lampGain(normalized_level)
           * edge_fade * edge_fade / (dist_squared + area_spread);
}

float lampIntensity(float normalized_level, float dist_squared) {
    return lampIntensity(normalized_level, dist_squared, false);
}

// Compare peak irradiance at the edge of the near query with a full
// lamp two such radii away. Only the dim tail can be combined into
// the diffuse field. A bright source keeps its entire projected shadow.
float extended_share(float level, bool full_block, vec3 tint) {
    const float edge_squared = NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;
    float reference = lampIntensity(1.0, 4.0 * edge_squared, true);
    float incident = max(tint.r, max(tint.g, tint.b)) * lampIntensity(level, edge_squared, full_block);
    return smoothstep(reference, 2.0 * reference, incident);
}

// Compensates self-luminous surface brightness by the glowing area fraction of the texture:
// small glowing filaments (low area ratio) appear brighter per pixel than full glowing blocks.
float maskGain(float glowing_area_ratio) {
    // A luminous texel without a measured area is still awaiting inspection.
    // Keep its authored value until we know it is a small filament.
    if (glowing_area_ratio <= 0.0) return 1.0;
    return 5.0 / (1.0 + 4.0 * glowing_area_ratio);
}

// Computes visible self-emission color from a block's base color while keeping dark frames/outlines unlit.
vec3 luminousPaint(vec3 base_color, float normalized_level, bool full_block) {
    float brightest_channel = max(base_color.r, max(base_color.g, base_color.b));
    float glow_coverage = full_block ? 1.0 : smoothstep(0.07, 0.49, brightest_channel);
    return base_color * (normalized_level * normalized_level * glow_coverage * (0.38 + 0.46 * brightest_channel));
}

// Stylizes molten lava emission using the green channel's high contrast to separate bright yellow crust from deep red lava.
vec3 molten(vec3 base_color) {
    float green = base_color.g;
    float hot_crust = saturate((green - 0.082) * 4.1);
    return KV_EMISSION
           * vec3(1.38 + 4.95 * green, 0.052 + 1.94 * green + 0.88 * hot_crust,
                  0.016 + 0.165 * green + 0.48 * hot_crust * hot_crust);
}
#endif
