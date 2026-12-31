#ifndef KV_INTERFACE
#define KV_INTERFACE
#include "/lib/core/materials.glsl"
// colortex5 is RGBA16 UNORM. The depth attachment belongs to the
// producer, so the material and its depth source must travel together.
const uint DISTANT_INTERFACE = 1u << 8u;
vec4 pack_interface(vec2 normal, uint material, float sky, bool distant, float emission) {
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

// At a near surface, Voxy's background must not claim this pixel.
InterfaceLayer unpack_interface(vec4 layer, bool near_surface) {
    uint code = uint(round(layer.z * 65535.0));
    if (near_surface && (code & DISTANT_INTERFACE) != 0u) return InterfaceLayer(vec2(0.0), MAT_NONE, 0.0, 0.0);
    return InterfaceLayer(layer.xy, int(code & 255u), layer.w, float((code >> 9u) & 15u) / 15.0);
}

// The sprite's clear texels can contain arbitrary RGB. Only the dye
// filters light in the volume. The painted rim covers the glass face.
vec3 glass_unit_transmission(int material, vec3 pigment) {
    return material == MAT_CLEAR_GLASS ? vec3(1.0) : mix(vec3(1.0), pigment, 0.69);
}

float window_print_coverage(float alpha) {
    return clamp((alpha - 0.36) / 0.64, 0.0, 1.0);
}

float window_print_transmission(float coverage) {
    return 1.0 - 0.83 * coverage;
}

// A luminous translucent sheet shows its own texture over the scene.
// Glass and water still own their optical paths even in lit variants.
bool is_emissive_sheet(InterfaceLayer layer) {
    return layer.emission > 0.0 && !is_glass_block(layer.material) && !is_water_material(layer.material);
}

#endif
