#ifndef KV_WORLD_DIRECTORY
#define KV_WORLD_DIRECTORY
#include "/lib/core/cell.glsl"
#include "/lib/core/storage.glsl"
// One directory shared by shadow capture, visible terrain and the receivers.
// Each 16 m section names 64 bricks. Vertex duplicates are idempotent.
// The two masks count occupied cells, never vertices or fragments.
const uint brick_edited = 1u;
const uint brick_light_changed = 4u;
const int local_brick_count = cellCount / (4 * 4 * 4);
const ivec3 sections = ivec3(32, 16, 32);
const int sectionCount = sections.x * sections.y * sections.z;
struct LampBrick {
    uint representative;
    uvec2 cells;
};
// Sprite rectangles are stable for the lifetime of an atlas. Resolve
// collisions by comparing both words, including cropped model faces.
const uint maskCount = 4096u;
layout(std430, binding = KV_BIND_BRICK_INDEX) buffer BrickIndex {
    // The two most recent terrain draws, indexed by frame parity.
    vec4 wind_basis[2];
    uvec2 pointSources[local_brick_count];
    uvec2 extended_sources[local_brick_count];
    // Surfaces and panes encountered by optical rays, in x + 4*z + 16*y order.
    // The separate geometry records still describe water for light transport.
    uvec2 optical_surfaces[local_brick_count];
    uint brick_flags[local_brick_count];
    // A mixed brick appears in both sets. Each mask is published independently.
    uvec2 vanillaBricks[sectionCount];
    uvec2 extraBricks[sectionCount];
    uvec4 spriteMasks[maskCount]; // centre, extent, inspected, mean emissive mask
    uint corner_count, mask_count, panel_count;
    uint directory[];
};

bool indexed_lamp(uint packed_cell) {
    return indexed_lamp(cellId(packed_cell), cellGlow(packed_cell));
}

// The fixed header describes bricks. Large tables live in a runtime-sized
// tail: declaring millions of individual elements is expensive at GL link
// time even for programs that only read the change mask. Units are uints.
const uint tagCount = 1u << 18u;
const uint spriteCount = 1u << 16u;
// Each regional lamp slot owns a second word for its accumulated model.
// A shared slot can still supply a color, never another block's geometry.
const uint lampModelBase = tagCount;
const uint shared_model_slot = 1u << 31u;
const uint spriteBase = lampModelBase + tagCount;
const uint faceBase = spriteBase + 2u * spriteCount;
const uint previousBase = faceBase + 6u * uint(cellCount);
const uint regionalBase = previousBase + 2u * uint(cellCount);
const uint regional_brick_count = uint(sectionCount) * 64u;
const uint words_per_regional_brick = 3u; // representative and a 64-bit cell mask
uint tagSlot(uint hash) {
    return hash & (tagCount - 1u);
}

uint spriteSlot(uint id) {
    return spriteBase + 2u * id;
}

uvec2 directoryPair(uint slot_index) {
    return uvec2(directory[slot_index], directory[slot_index + 1u]);
}

uint regionalSlot(int brick_index) {
    return regionalBase + words_per_regional_brick * uint(brick_index);
}

uint maskSlot(uvec2 rect) {
    uint rect_hash = rect.x * 2654435769u ^ rect.y * 2246822519u;
    return (rect_hash ^ (rect_hash >> 16u)) & (maskCount - 1u);
}

float spriteMaskFill(uvec2 rect) {
    uint first = maskSlot(rect);
    for (uint slot_index = 0u; slot_index < 8u; slot_index++) {
        uvec4 entry = spriteMasks[(first + slot_index) & (maskCount - 1u)];
        if (entry.x == 0u) break;
        if (entry.xy == rect) return uintBitsToFloat(entry.w);
    }
    return 0.0;
}

// The same unmodified atlas rectangle can be shared by many blocks.
// A reference also carries that face's tint and its tangent frame.
uint faceSlot(ivec3 cell, vec3 face_normal) {
    vec3 absolute_normal = abs(face_normal);
    int axis = absolute_normal.y > max(absolute_normal.x, absolute_normal.z) ? 1
               : absolute_normal.x > absolute_normal.z                       ? 0
                                                                             : 2;
    return faceBase
           + uint(cell.x + extent.x * (cell.z + extent.z * cell.y)
                  + cellCount * (axis * 2 + int(face_normal[axis] > 0.0)));
}

// The sprite slot occupies the low 16 bits. Store the signed tangent axis
// and handedness so secondary hits can reconstruct the original UV frame.
uint encode_face_attributes(vec3 tint, vec3 tangent, float handedness) {
    vec3 absolute_tangent = abs(tangent);
    uint axis = absolute_tangent.y > max(absolute_tangent.x, absolute_tangent.z) ? 1u
                : absolute_tangent.x > absolute_tangent.z                        ? 0u
                                                                                 : 2u;
    uvec3 rgb = uvec3(round(clamp(tint, 0.0, 1.0) * 15.0));
    uint frame = axis * 2u + uint(tangent[axis] > 0.0) + 8u * uint(handedness > 0.0);
    return (rgb.r << 28u) | (rgb.g << 24u) | (rgb.b << 20u) | (frame << 16u);
}

void decode_face_attributes(uint face_reference, vec3 face_normal, out vec3 tint, out vec3 texture_tangent,
                            out vec3 texture_bitangent) {
    tint = vec3((uvec3(face_reference) >> uvec3(28, 24, 20)) & 15u) / 15.0;
    uint orientation_bits = (face_reference >> 16u) & 15u;
    texture_tangent = vec3(0.0);
    texture_tangent[(orientation_bits >> 1u) & 3u] = (orientation_bits & 1u) != 0u ? 1.0 : -1.0;
    texture_bitangent = cross(texture_tangent, face_normal) * ((orientation_bits & 8u) != 0u ? 1.0 : -1.0);
}

LampBrick loadLampBrick(int brick_index) {
    uint slot_index = regionalSlot(brick_index);
    return LampBrick(directory[slot_index], directoryPair(slot_index + 1u));
}

ivec3 sectionOrigin() {
    return (cameraPositionInt >> 4) - sections / 2;
}

int sectionIndex(ivec3 section_offset) {
    return section_offset.x + sections.x * (section_offset.z + sections.z * section_offset.y);
}

int brick_bit_index(ivec3 local_offset) {
    return local_offset.x + 4 * local_offset.z + 16 * local_offset.y;
}

ivec3 brick_offset_from_bit(int offset_index) {
    return ivec3(offset_index & 3, offset_index >> 4, (offset_index >> 2) & 3);
}

// An invertible permutation gives an 18-bit slot and an 8-bit tag.
// Fold the high bits into the slot too. Otherwise lamps on successive
// floors of a building always alias and lose their model information.
uint lampHash(uint addr) {
    uint mixed = (addr * 2654435769u) & 0x3ffffffu;
    return mixed ^ (mixed >> 13u);
}

uint lampTag(int brick_index, int index) {
    return uint(brick_index * 64 + index);
}

uint encode_lamp(int block_class, uint level, vec3 paint) {
    // Four level bits, eight class bits, RGB444. The low byte of the
    // directory entry remains the collision tag.
    uvec3 packed_color = uvec3(round(clamp(paint, 0.0, 1.0) * 15.0));
    return (level << 20u) | (uint(block_class & 255) << 12u) | (packed_color.r << 8u) | (packed_color.g << 4u)
           | packed_color.b;
}

// recordLamp publishes the maximum encoded lamp in each brick. The level
// occupies the high bits, so it bounds every source, including shared slots.
float encoded_lamp_level(uint lamp_code) {
    return float(lamp_code >> 20u);
}

struct RegionalLamp {
    int block_class;
    uint model;
    float level;
    vec3 tint;
};

RegionalLamp read_lamp(int brick_index, int cell_index, uint representative) {
    uint hash = lampHash(lampTag(brick_index, cell_index));
    uint entry = directory[tagSlot(hash)];
    bool matches = (entry & 255u) == (hash >> 18u);
    uint lamp_code = matches ? entry >> 8u : representative;
    uint model = directory[lampModelBase + tagSlot(hash)];
    if (!matches || (model & shared_model_slot) != 0u) model = 0u;
    vec3 tint = vec3((uvec3(lamp_code) >> uvec3(8, 4, 0)) & 15u) / 15.0;
    return RegionalLamp(int((lamp_code >> 12u) & 255u), model, encoded_lamp_level(lamp_code), tint);
}

int brickIndex(ivec3 cell) {
    ivec3 brick = cell >> 2;
    return flatten(brick.xzy, extent.xz / 4);
}

bool brick_was_edited(ivec3 cell) {
    return worldContains(cell) && (brick_flags[brickIndex(cell)] & brick_edited) != 0u;
}

int take_first_bit(inout uvec2 mask) {
    int mask_word = mask.x == 0u ? 1 : 0;
    int bit_index = 32 * mask_word + findLSB(mask[mask_word]);
    mask[mask_word] &= mask[mask_word] - 1u;
    return bit_index;
}

ivec3 take_lamp_cell(inout uvec2 mask, ivec3 cell) {
    return (cell & ~3) + brick_offset_from_bit(take_first_bit(mask));
}

// Inclusive clipping in brick-local coordinates. Each 16-bit layer
// contains four Z rows of four consecutive X bits.
uvec2 brick_box(ivec3 lower, ivec3 upper) {
    uint columns = 0x11111111u * ((2u << upper.x) - (1u << lower.x));
    uint rows = 0x00010001u * ((0xffffu >> (4 * (3 - upper.z))) & (0xffffu << (4 * lower.z)));
    uint layers = (2u << upper.y) - (1u << lower.y);
    uvec2 pair = uvec2(layers, layers >> 2u);
    uvec2 slices = (pair & 1u) * 0xffffu | ((pair >> 1u) & 1u) * 0xffff0000u;
    return slices & (columns & rows);
}

uvec2 brick_lamp_mask(ivec3 cell) {
    return worldContains(cell) ? pointSources[brickIndex(cell)] : uvec2(0);
}

ivec3 wrapped_world_cell(ivec3 cell) {
    return (cell + cellOrigin()) & (extent - 1);
}

int world_slot_index(ivec3 cell) {
    ivec3 slot = wrapped_world_cell(cell);
    return flatten(slot.xzy, extent.xz);
}

// A persistent slot wraps in world space. Convert back to this frame's
// camera-relative voxel window before fetching a source or its geometry.
ivec3 cell_from_world_slot(int index) {
    ivec3 slot = ivec3(index % extent.x, index / (extent.x * extent.z), (index / extent.x) % extent.z);
    return (slot - cellOrigin()) & (extent - 1);
}
#endif
