#ifndef KV_INTERFACE
#define KV_INTERFACE
#include "/lib/core/materials.glsl"
// colortex5 is RGBA16 UNORM. The depth attachment belongs to the
// producer, so the material and its depth source must travel together.
const uint DISTANT_INTERFACE = 1u << 8u;
vec4 packInterface(vec2 normal, uint material, float sky, bool distant, float emission) {
    uint code = material | (distant ? DISTANT_INTERFACE : 0u);
    // The block's own light level is independent of the neighbouring light
    // in the lightmap. Store it above the material and depth-source bits.
    code |= uint(round(15.0 * clamp(emission, 0.0, 1.0))) << 9u;
    return vec4(normal, float(code) / 65535.0, sky);
}

struct InterfaceLayer {
    vec2 normal;
    int material;
    float sky;
    float emission;
};

// A luminous translucent sheet shows its own texture over the scene.
// Glass and water still own their optical paths even in lit variants.
bool is_emissive_sheet(InterfaceLayer layer) {
    return layer.emission > 0.0 && !is_glass_block(layer.material) && !is_water_material(layer.material);
}

#endif
