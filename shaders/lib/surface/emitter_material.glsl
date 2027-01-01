#ifndef KV_EMITTER_MATERIAL
#define KV_EMITTER_MATERIAL
#include "/lib/core/settings.glsl"
#include "/lib/core/materials.glsl"

// With item lights off, some drivers fold the empty item to material 0
// before eliminating the unused amethyst branch. Keep both lookups in range.
int amethyst_stage(int material_id) {
    return clamp(material_id - MAT_SMALL_BUD, 0, MAT_AMETHYST_CLUSTER - MAT_SMALL_BUD);
}

// The optional glow for coral and amethyst affects two different things.
// This mask controls the visible surface. The light level below controls
// the illumination cast onto neighbors, in Minecraft's 0..15 units.
float default_emission_mask(int material_id) {
    if (enable_coral_glow && is_coral(material_id)) return 0.035;
    if (enable_amethyst_glow && is_amethyst_growth(material_id))
        return vec4(0.025, 0.032, 0.04, 0.05)[amethyst_stage(material_id)];
    return 0.0;
}

float vanilla_lamp_level(int material_id, float vanilla_level) {
    if (is_coral(material_id)) return 0.0;
    if (is_amethyst_growth(material_id))
        return float(material_id - MAT_SMALL_BUD + 1 + int(material_id >= MAT_LARGE_BUD));
    return clamp(vanilla_level, 0.0, 15.0);
}

bool is_panel_light(int material_id) {
    return material_id == MAT_SEA_LANTERN || material_id == MAT_GLOWSTONE
           || material_id == MAT_VERDANT_FROGLIGHT || material_id == MAT_PEARLESCENT_FROGLIGHT;
}

float enhanced_lamp_level(int material_id) {
    return is_amethyst_growth(material_id) ? float(material_id - MAT_SMALL_BUD + 8) : 9.0;
}

float emitted_light_level(int material_id, float vanilla_level) {
    if (default_emission_mask(material_id) > 0.0) return enhanced_lamp_level(material_id);
    return vanilla_lamp_level(material_id, vanilla_level);
}

// Unlike placed blocks, carried or dropped block models have no
// at_midBlock.w. Only an explicit item level or a glowing material emits.
float item_light_level(int mapping) {
    if (!has_material_mapping(mapping)) return 0.0;
    return emitted_light_level(block_material(mapping), float(mapping >> 8)) / 15.0;
}

// Mapped colors follow the block classes in block.properties.
vec3 mapped_lamp_color(int material_id) {
    if (material_id == MAT_WARM_LIGHT) return vec3(1.0, 0.463, 0.157); // Torch, lantern, campfire
    if (material_id == MAT_SOUL_LIGHT) return vec3(0.196, 0.871, 1.0); // Soul torch, soul lantern
    if (material_id == MAT_SEA_LANTERN || material_id == MAT_END_ROD)
        return vec3(0.725, 0.918, 1.0);                                    // Sea lantern, end rod
    if (material_id == MAT_REDSTONE_LIGHT) return vec3(1.0, 0.086, 0.031); // Redstone torch / lamp accent
    if (material_id == MAT_GLOWSTONE) return vec3(1.0, 0.678, 0.341);    // Glowstone, shroomlight, ochre froglight
    if (material_id == MAT_PORTAL_LIGHT) return vec3(0.588, 0.329, 1.0); // Nether portal, respawn anchor
    if (material_id == MAT_TEAL_LIGHT || material_id == MAT_VERDANT_FROGLIGHT)
        return vec3(0.384, 0.961, 0.784);                                       // Copper torch, verdant froglight
    if (material_id == MAT_PEARLESCENT_FROGLIGHT) return vec3(0.97, 0.72, 1.0); // Pearlescent froglight
    if (is_amethyst_growth(material_id)) return vec3(0.65, 0.35, 1.0);                     // Amethyst buds & clusters
    if (material_id >= MAT_BRAIN_FAN && material_id <= MAT_TUBE_FAN)
        material_id -= MAT_BRAIN_FAN - MAT_BRAIN_CORAL; // Coral fans share coral colors
    if (material_id == MAT_BRAIN_CORAL) return vec3(1.0, 0.318, 0.518);
    if (material_id == MAT_BUBBLE_CORAL) return vec3(0.737, 0.349, 1.0);
    if (material_id == MAT_FIRE_CORAL) return vec3(1.0, 0.192, 0.141);
    if (material_id == MAT_HORN_CORAL) return vec3(1.0, 0.718, 0.149);
    if (material_id == MAT_TUBE_CORAL) return vec3(0.247, 0.420, 1.0);
    if (material_id == MAT_LAVA) return vec3(1.0, 0.259, 0.031);
    return vec3(1.0);
}

// Lava has a dedicated tint even though its ID precedes the lamp classes.
bool uses_sprite_tint(int material_id) {
    return material_id != MAT_LAVA && material_id < MAT_WARM_LIGHT;
}

// Converts an sRGB texture sample to normalized linear chromaticity (brightest channel = 1.0).
vec3 normalized_sprite_tint(vec3 srgb_color) {
    vec3 linear_rgb = srgb_color * srgb_color;
    float max_channel = max(linear_rgb.r, max(linear_rgb.g, linear_rgb.b));
    return max_channel > 0.0 ? linear_rgb / max_channel : vec3(1.0);
}

// Returns the transported light power * tint for a glowing block (dimmer for small crystals/corals/end rods).
vec3 mapped_lamp_flux(int material_id) {
    float power = 1.0;
    if (material_id == MAT_END_ROD) power = 0.20;
    if (enable_amethyst_glow && is_amethyst_growth(material_id))
        power = vec4(0.32, 0.34, 0.36, 0.38)[amethyst_stage(material_id)];
    if (is_coral(material_id)) power = 0.40;
    return mapped_lamp_color(material_id) * power;
}

// Both light lists must derive the same color from the captured block.
// Only unmapped lamps use their sprite instead of a material light profile.
vec3 emitter_tint(int material_id, vec3 sprite_color) {
    return uses_sprite_tint(material_id) ? normalized_sprite_tint(sprite_color) : mapped_lamp_flux(material_id);
}

#endif
