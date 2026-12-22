#ifndef KV_CELLS
#define KV_CELLS
#include "/lib/core/view.glsl"
#include "/lib/surface/emission.glsl"
#include "/lib/surface/emitter_material.glsl"
vec3 lampTint(int id) {
    if (id == 40) return vec3(1.0, 0.463, 0.157);
    if (id == 41) return vec3(0.196, 0.871, 1.0);
    if (id == 42 || id == 48) return vec3(0.725, 0.918, 1.0);
    if (id == 43) return vec3(1.0, 0.086, 0.031);
    if (id == 44) return vec3(1.0, 0.678, 0.341);
    if (id == 45) return vec3(0.588, 0.329, 1.0);
    if (id == 46 || id == 63) return vec3(0.384, 0.961, 0.784);
    if (id == 47) return vec3(0.97, 0.72, 1.0);
    if (crystal(id)) return vec3(0.65, 0.35, 1.0);
    if (id >= 58 && id <= 62) id -= 5;
    if (id == 53) return vec3(1.0, 0.318, 0.518);
    if (id == 54) return vec3(0.737, 0.349, 1.0);
    if (id == 55) return vec3(1.0, 0.192, 0.141);
    if (id == 56) return vec3(1.0, 0.718, 0.149);
    if (id == 57) return vec3(0.247, 0.420, 1.0);
    if (id == MAT_LAVA) return vec3(1.0, 0.259, 0.031);
    return vec3(1.0);
}
// Block emission supplies a level even when a mod supplies no mapping.
bool useSpriteColour(int id) { return id != MAT_LAVA && id < 40; }
vec3 spriteTint(vec3 base) {
    vec3 rgb = base*base;
    float value = max(rgb.r, max(rgb.g, rgb.b));
    return value>0.0 ? rgb/value : vec3(1.0);
}
// Power affects transport only. The luminous surface keeps its own tint.
vec3 lampFlux(int id) {
    float power = 1.0;
    if (id == 48) power = 0.20;
    if (crystal(id) && defaultMask(id)>0.0) power = vec4(0.32, 0.34, 0.36, 0.38)[id-49];
    if (coral(id)) power = 0.40;
    return lampTint(id)*power;
}
// Keep receiver tiles aligned with world space. The eye stays within
// four cells of the centre, including across Iris camera recentres.
const ivec3 extent = ivec3(128, 64, 128);
const int cellCount = extent.x*extent.y*extent.z;
ivec3 cellOrigin() {return ((cameraPositionInt+4)&~7)-extent/2; }
vec3 eyePoint() {return vec3(cameraPositionInt-cellOrigin())+cameraPositionFract; }
vec3 cellSpace(vec3 p) {return p+eyePoint(); }
bool resident(ivec3 p, ivec3 size) { return all(lessThan(uvec3(p), uvec3(size))); }
// One stable atomic winner per cell. Emission has priority over non-emissive overlays.
// An explicit presence bit distinguishes a default block from an unobserved cell.
uint encodeCell(int id, float level, vec3 tint) {
    uvec3 rgb = uvec3(round(clamp(tint, 0.0, 1.0)*63.0));
    return (uint(round(level)) << 28u) | (1u << 27u) | (uint(id != MAT_WATER) << 26u)
         | (uint(max(0, id) & 255u) << 18u) | (rgb.r << 12u) | (rgb.g << 6u) | rgb.b;
}
int cellId(uint v) {return int((v>>18u)&255u); }
float cellGlow(uint v) { return float(v>>28u)/15.0; }
vec3 cellColor(uint v) { return vec3((uvec3(v)>>uvec3(12, 6, 0))&63u)/63.0; }
vec3 transmission(uint v) {
    if (v == 0u) return vec3(1.0);
    int id = cellId(v);
    if (id == MAT_LEAVES) return vec3(0.42, 0.61, 0.34);
    if (id == MAT_FOLIAGE) return vec3(0.84, 0.91, 0.77);
    if (id == MAT_WATER) return vec3(0.76, 0.89, 0.95);
    if (id == MAT_GLASS) return mix(vec3(0.1), cellColor(v), 0.82);
    if (id == MAT_STAINED || id == MAT_ICE) return vec3(0.94);
    if (id >= 40 || cellGlow(v)>0.0) return vec3(0.68);
    return vec3(0.0);
}
#endif
