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

float regional_coverage(vec3 eye_offset) {
    return (1.0 - smoothstep(192.0, 224.0, max(abs(eye_offset.x), abs(eye_offset.z))))
           * (1.0 - smoothstep(76.0, 104.0, abs(eye_offset.y)));
}

// 4 x 4 x 4 bricks per section. Reject outlying bricks before reading any cells.
uvec2 section_support(vec3 to_section_origin, float radius) {
    vec3 receiver_in_section = -to_section_origin;
    const float half_section = 0.5 * float(section_edge);
    const float blocks_to_bricks = 1.0 / float(brick_edge);
    if (any(greaterThanEqual(abs(receiver_in_section - half_section), vec3(half_section + radius)))) return uvec2(0u);
    ivec3 first = max(ivec3(0), ivec3(floor((receiver_in_section - radius) * blocks_to_bricks)));
    ivec3 last = min(ivec3(section_brick_edge - 1), ivec3(floor((receiver_in_section + radius) * blocks_to_bricks)));
    return brick_box(first, last);
}

// Work relative to the directory in block units. Subtract integer origins
// before adding the fractional position, even at the world border.
vec3 regional_position(vec3 eye_offset) {
    ivec3 origin = regional_section_origin() * section_edge;
    return eye_offset + cameraPositionFract + vec3(cameraPositionInt - origin);
}

// Use the same sparse section walk for surface and volume receivers.
struct RegionalSearch {
    ivec3 first;
    ivec3 last;
    ivec3 next_section;
};

RegionalSearch regional_search(vec3 receiver, float radius) {
    ivec3 first = max(ivec3(0), ivec3(floor((receiver - radius) / float(section_edge))));
    ivec3 last = min(regional_extent - 1, ivec3(floor((receiver + radius) / float(section_edge))));
    return RegionalSearch(first, last, first);
}

bool next_lamp_section(inout RegionalSearch search, out ivec3 origin, out int page) {
    ivec3 section = search.next_section;
    if (any(greaterThan(section, search.last))) return false;
    page = regional_section_index(section);
    origin = section * section_edge;
    if (++search.next_section.x > search.last.x) {
        search.next_section.x = search.first.x;
        if (++search.next_section.z > search.last.z) {
            search.next_section.z = search.first.z;
            ++search.next_section.y;
        }
    }
    return true;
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
