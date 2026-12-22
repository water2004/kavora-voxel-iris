#ifndef KV_CELLS
#define KV_CELLS
#include "/lib/view.glsl"
#include "/lib/emission.glsl"
#include "/lib/emitter_material.glsl"
vec3 lampTint(int id) {
    if (id == 40) return vec3(1., .463, .157);
    if (id == 41) return vec3(.196, .871, 1.);
    if (id == 42 || id == 48) return vec3(.725, .918, 1.);
    if (id == 43) return vec3(1., .086, .031);
    if (id == 44) return vec3(1., .678, .341);
    if (id == 45) return vec3(.588, .329, 1.);
    if (id == 46 || id == 63) return vec3(.384, .961, .784);
    if (id == 47) return vec3(.97, .72, 1.);
    if (crystal(id)) return vec3(.65, .35, 1.);
    if (id >= 58 && id <= 62) id -= 5;
    if (id == 53) return vec3(1., .318, .518);
    if (id == 54) return vec3(.737, .349, 1.);
    if (id == 55) return vec3(1., .192, .141);
    if (id == 56) return vec3(1., .718, .149);
    if (id == 57) return vec3(.247, .420, 1.);
    if (id == MAT_LAVA) return vec3(1., .259, .031);
    return vec3(1.);
}
// Block emission supplies a level even when a mod supplies no mapping.
bool useSpriteColour(int id) { return id != MAT_LAVA && id < 40; }
vec3 spriteTint(vec3 base) {
    vec3 rgb = base*base;
    float value = max(rgb.r, max(rgb.g, rgb.b));
    return value>0. ? rgb/value : vec3(1.);
}
// Power affects transport only. The luminous surface keeps its own tint.
vec3 lampFlux(int id) {
    float power = 1.;
    if (id == 48) power = .20;
    if (crystal(id) && defaultMask(id)>0.) power = vec4(.32, .34, .36, .38)[id-49];
    if (coral(id)) power = .40;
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
    uvec3 rgb = uvec3(round(clamp(tint, 0., 1.)*63.));
    return (uint(round(level)) << 28u) | (1u << 27u) | (uint(id != MAT_WATER) << 26u)
         | (uint(max(0, id) & 255u) << 18u) | (rgb.r << 12u) | (rgb.g << 6u) | rgb.b;
}
int cellId(uint v) {return int((v>>18u)&255u); }
float cellGlow(uint v) { return float(v>>28u)/15.; }
vec3 cellColor(uint v) { return vec3((uvec3(v)>>uvec3(12, 6, 0))&63u)/63.; }
vec3 transmission(uint v) {
    if (v == 0u) return vec3(1.);
    int id = cellId(v);
    if (id == MAT_LEAVES) return vec3(.42, .61, .34);
    if (id == MAT_FOLIAGE) return vec3(.84, .91, .77);
    if (id == MAT_WATER) return vec3(.76, .89, .95);
    if (id == MAT_GLASS) return mix(vec3(.1), cellColor(v), .82);
    if (id == MAT_STAINED || id == MAT_ICE) return vec3(.94);
    if (id >= 40 || cellGlow(v)>0.) return vec3(.68);
    return vec3(0.);
}
#endif
