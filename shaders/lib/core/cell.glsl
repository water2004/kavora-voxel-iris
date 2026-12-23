#ifndef KV_CELLS
#define KV_CELLS
#include "/lib/core/view.glsl"
#include "/lib/surface/emission.glsl"
#include "/lib/surface/emitter_material.glsl"

// Returns the emitted RGB light color for each mapped glowing block ID (see block.properties).
vec3 lampTint(int material_id) {
    if (material_id == 40) return vec3(1.0, 0.463, 0.157);        // Torch, lantern, campfire
    if (material_id == 41) return vec3(0.196, 0.871, 1.0);        // Soul torch, soul lantern
    if (material_id == 42 || material_id == 48) return vec3(0.725, 0.918, 1.0); // Sea lantern, end rod
    if (material_id == 43) return vec3(1.0, 0.086, 0.031);        // Redstone torch / lamp accent
    if (material_id == 44) return vec3(1.0, 0.678, 0.341);        // Glowstone, shroomlight, ochre froglight
    if (material_id == 45) return vec3(0.588, 0.329, 1.0);        // Crying obsidian, respawn anchor
    if (material_id == 46 || material_id == 63) return vec3(0.384, 0.961, 0.784); // Copper torch, verdant froglight
    if (material_id == 47) return vec3(0.97, 0.72, 1.0);          // Pearlescent froglight
    if (crystal(material_id)) return vec3(0.65, 0.35, 1.0);       // Amethyst buds & clusters
    if (material_id >= 58 && material_id <= 62) material_id -= 5; // Coral fans share coral colors
    if (material_id == 53) return vec3(1.0, 0.318, 0.518);
    if (material_id == 54) return vec3(0.737, 0.349, 1.0);
    if (material_id == 55) return vec3(1.0, 0.192, 0.141);
    if (material_id == 56) return vec3(1.0, 0.718, 0.149);
    if (material_id == 57) return vec3(0.247, 0.420, 1.0);
    if (material_id == MAT_LAVA) return vec3(1.0, 0.259, 0.031);
    return vec3(1.0);
}

// Modded or unmapped glowing blocks (ID < 40, excluding lava) derive their light color from their texture.
bool useSpriteColour(int material_id) { return material_id != MAT_LAVA && material_id < 40; }

// Converts an sRGB texture sample to normalized linear chromaticity (brightest channel = 1.0).
vec3 spriteTint(vec3 srgb_color) {
    vec3 linear_rgb = srgb_color * srgb_color;
    float max_channel = max(linear_rgb.r, max(linear_rgb.g, linear_rgb.b));
    return max_channel > 0.0 ? linear_rgb / max_channel : vec3(1.0);
}

// Returns the transported light power * tint for a glowing block (dimmer for small crystals/corals/end rods).
vec3 lampFlux(int material_id) {
    float power = 1.0;
    if (material_id == 48) power = 0.20;
    if (crystal(material_id) && defaultMask(material_id) > 0.0) power = vec4(0.32, 0.34, 0.36, 0.38)[material_id - 49];
    if (coral(material_id)) power = 0.40;
    return lampTint(material_id) * power;
}

// 3D voxel grid dimensions (128 x 64 x 128 blocks) centered around the camera,
// snapped to 8-block boundaries so voxel addresses stay stable as the player moves.
const ivec3 extent = ivec3(128, 64, 128);
const int cellCount = extent.x * extent.y * extent.z;

// World integer block coordinate of voxel cell (0, 0, 0).
ivec3 cellOrigin() { return ((cameraPositionInt + 4) & ~7) - extent / 2; }
// Camera eye position expressed in voxel-grid coordinates.
vec3 eyePoint() { return vec3(cameraPositionInt - cellOrigin()) + cameraPositionFract; }
// Converts a camera-relative world position into voxel-grid coordinates.
vec3 cellSpace(vec3 pos_relative_to_camera) { return pos_relative_to_camera + eyePoint(); }
// True when integer voxel position voxel_pos lies inside [0, grid_size).
bool resident(ivec3 voxel_pos, ivec3 grid_size) { return all(lessThan(uvec3(voxel_pos), uvec3(grid_size))); }

// Packs one voxel's material, glow level, and 6-bit RGB color into a 32-bit uint for atomicMax capture:
//   bits 28..31: glow level (0..15, highest priority so lights beat non-glowing overlays)
//   bit  27:     presence flag (distinguishes occupied cell from empty air)
//   bit  26:     non-water flag (so waterlogged blocks beat water)
//   bits 18..25: material_id (0..255)
//   bits  0..17: 6-bit-per-channel RGB color
uint encodeCell(int material_id, float light_level, vec3 block_color) {
    uvec3 rgb6 = uvec3(round(clamp(block_color, 0.0, 1.0) * 63.0));
    return (uint(round(light_level)) << 28u) | (1u << 27u) | (uint(material_id != MAT_WATER) << 26u)
         | (uint(max(0, material_id) & 255u) << 18u) | (rgb6.r << 12u) | (rgb6.g << 6u) | rgb6.b;
}

int cellId(uint packed_cell) { return int((packed_cell >> 18u) & 255u); }
float cellGlow(uint packed_cell) { return float(packed_cell >> 28u) / 15.0; }
vec3 cellColor(uint packed_cell) { return vec3((uvec3(packed_cell) >> uvec3(12, 6, 0)) & 63u) / 63.0; }

// Fraction of light transmitted through a voxel cell during GI / shadow ray marching (1 = air, 0 = opaque solid).
vec3 transmission(uint packed_cell) {
    if (packed_cell == 0u) return vec3(1.0);
    int material_id = cellId(packed_cell);
    if (material_id == MAT_LEAVES) return vec3(0.42, 0.61, 0.34);
    if (material_id == MAT_FOLIAGE) return vec3(0.84, 0.91, 0.77);
    if (material_id == MAT_WATER) return vec3(0.76, 0.89, 0.95);
    if (material_id == MAT_TINTED_GLASS) return mix(vec3(0.1), cellColor(packed_cell), 0.82);
    if (material_id == MAT_CLEAR_GLASS || material_id == MAT_ICE) return vec3(0.94);
    if (material_id >= 40 || cellGlow(packed_cell) > 0.0) return vec3(0.68);
    return vec3(0.0);
}
#endif
