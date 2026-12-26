#ifndef KV_WATER_DYE
#define KV_WATER_DYE
#include "/lib/core/materials.glsl"

// Keep hue independent of sprite animation, face shading and light level.
// Achromatic water contributes no extra absorption, even on black frames.
vec3 water_chroma(vec3 color) {
    float brightest = max(color.r, max(color.g, color.b));
    return brightest > 0.0 ? color / brightest : vec3(1.0);
}

// The linear tint is the relative transmission through four blocks.
// Work in optical depth so adjacent water segments add, and short paths
// stay clear. Keep zero channels finite at the voxel's six-bit precision.
vec3 dye_absorption(int material, vec3 color) {
    if (material != MAT_COLORED_WATER) return vec3(0.0);
    vec3 tint = max(water_chroma(color), vec3(1.0 / 63.0));
    return -log(tint * tint) / 4.0;
}
#endif
