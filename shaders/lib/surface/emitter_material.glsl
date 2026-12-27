#ifndef KV_EMITTER_MATERIAL
#define KV_EMITTER_MATERIAL
#include "/lib/core/settings.glsl"
#include "/lib/core/materials.glsl"
bool crystal(int id) {
    return id >= MAT_SMALL_BUD && id <= MAT_AMETHYST_CLUSTER;
}

bool coral(int id) {
    return id >= MAT_BRAIN_CORAL && id <= MAT_TUBE_FAN;
}

float defaultMask(int id) {
    if (enable_coral_glow && coral(id)) return 0.035;
    if (enable_amethyst_glow && crystal(id)) return vec4(0.025, 0.032, 0.04, 0.05)[id - MAT_SMALL_BUD];
    return 0.0;
}

float nativeLevel(int id, float vanilla_level) {
    if (coral(id)) return 0.0;
    if (crystal(id)) return float(id - MAT_SMALL_BUD + 1 + (id >= MAT_LARGE_BUD ? 1 : 0));
    return clamp(vanilla_level, 0.0, 15.0);
}

bool panelLight(int id) {
    return id == MAT_SEA_LANTERN || id == MAT_GLOWSTONE || id == MAT_VERDANT_FROGLIGHT
           || id == MAT_PEARLESCENT_FROGLIGHT;
}

float maskLevel(int id) {
    return crystal(id) ? float(id - MAT_SMALL_BUD + 8) : 9.0;
}

float opticalLevel(int material_id, float vanilla_level) {
    return defaultMask(material_id) > 0.0 ? maskLevel(material_id) : nativeLevel(material_id, vanilla_level);
}

// Returns the emitted RGB light color for each mapped glowing block ID (see block.properties).
vec3 lampTint(int material_id) {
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
    if (crystal(material_id)) return vec3(0.65, 0.35, 1.0);                     // Amethyst buds & clusters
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

// Modded or unmapped glowing blocks (ID < 40, excluding lava) derive their light color from their texture.
bool useSpriteColour(int material_id) {
    return material_id != MAT_LAVA && material_id < MAT_WARM_LIGHT;
}

// Converts an sRGB texture sample to normalized linear chromaticity (brightest channel = 1.0).
vec3 spriteTint(vec3 srgb_color) {
    vec3 linear_rgb = srgb_color * srgb_color;
    float max_channel = max(linear_rgb.r, max(linear_rgb.g, linear_rgb.b));
    return max_channel > 0.0 ? linear_rgb / max_channel : vec3(1.0);
}

// Returns the transported light power * tint for a glowing block (dimmer for small crystals/corals/end rods).
vec3 lampFlux(int material_id) {
    float power = 1.0;
    if (material_id == MAT_END_ROD) power = 0.20;
    if (crystal(material_id) && defaultMask(material_id) > 0.0)
        power = vec4(0.32, 0.34, 0.36, 0.38)[material_id - MAT_SMALL_BUD];
    if (coral(material_id)) power = 0.40;
    return lampTint(material_id) * power;
}

// Both light lists must derive the same color from the captured block.
// Only unmapped lamps use their sprite instead of a material light profile.
vec3 emitter_tint(int material_id, vec3 sprite_color) {
    return useSpriteColour(material_id) ? spriteTint(sprite_color) : lampFlux(material_id);
}

#endif
