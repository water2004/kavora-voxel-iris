#ifndef KV_REGIONAL_LAMPS
#define KV_REGIONAL_LAMPS
#include "/lib/world/directory.glsl"

// Regional emitters are grouped by 16-block section, then by 4-block
// brick and cell. Brick and cell masks both use X, Z, Y order.
struct LampBrick {
    uint representative;
    uvec2 cells;
};

LampBrick read_lamp_brick(int brick_index) {
    uint slot_index = regional_brick_address(brick_index);
    return LampBrick(directory[slot_index], directory_pair(slot_index + 1u));
}

ivec3 regional_section_origin() {
    return (cameraPositionInt >> section_shift) - regional_extent / 2;
}

int regional_section_index(ivec3 section_offset) {
    return flatten(section_offset.xzy, regional_extent.xz);
}

int regional_brick_index(int section_index, int bit_in_section) {
    return section_index * bricks_per_section + bit_in_section;
}

// An invertible permutation gives an 18-bit slot and an 8-bit tag.
// Fold the high bits into the slot too. Otherwise lamps on successive
// floors of a building always alias and lose their model information.
uint lamp_lookup_key(int brick_index, int cell_index) {
    uint address = uint(brick_index * cells_per_brick + cell_index);
    uint mixed = (address * 2654435769u) & 0x3ffffffu;
    return mixed ^ (mixed >> 13u);
}

uint encode_lamp(int block_class, uint level, vec3 paint) {
    // Four level bits, eight class bits, RGB444. The low byte of the
    // directory entry remains the collision tag.
    uvec3 packed_color = uvec3(round(clamp(paint, 0.0, 1.0) * 15.0));
    return (level << 20u) | (uint(block_class & 255) << 12u) | (packed_color.r << 8u) | (packed_color.g << 4u)
           | packed_color.b;
}

// record_regional_lamp publishes the maximum encoded lamp in each brick. The level
// occupies the high bits, so it bounds every source, including shared slots.
float encoded_lamp_level(uint lamp_code) {
    return float(lamp_code >> 20u);
}

struct RegionalLamp {
    int block_class;
    uint model;
    float level;  // Block light units (0..15), before normalizing for shading.
    vec3 tint;
};

RegionalLamp read_lamp(int brick_index, int cell_index, uint representative) {
    uint hash = lamp_lookup_key(brick_index, cell_index);
    uint slot = lamp_slot_index(hash);
    uint entry = directory[slot];
    bool matches = (entry & 255u) == (hash >> lamp_slot_bits);
    uint lamp_code = matches ? entry >> 8u : representative;
    uint model = directory[lamp_model_base + slot];
    if (!matches || (model & shared_model_slot) != 0u) model = 0u;
    vec3 tint = vec3((uvec3(lamp_code) >> uvec3(8, 4, 0)) & 15u) / 15.0;
    return RegionalLamp(int((lamp_code >> 12u) & 255u), model, encoded_lamp_level(lamp_code), tint);
}

#endif
