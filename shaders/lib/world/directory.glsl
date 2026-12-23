#ifndef KV_WORLD_DIRECTORY
#define KV_WORLD_DIRECTORY
#include "/lib/core/cell.glsl"
// One directory shared by shadow capture, visible terrain and the receivers.
// Each 16 m section names 64 bricks. Vertex duplicates are idempotent.
// The two masks count occupied cells, never vertices or fragments.
const ivec3 sections = ivec3(32, 16, 32);
const int sectionCount = sections.x * sections.y * sections.z;
struct LampBrick {
    uint representative;
    uint low;
    uint high;
};
// Sprite rectangles are stable for the lifetime of an atlas. Resolve
// collisions by comparing both words, including cropped model faces.
const uint maskCount = 4096u;
layout(std430, binding = KV_BIND_BRICK_INDEX) buffer BrickIndex {
    uvec2 pointSources[16384];
    uint changes[16384];
    uvec2 activeBricks[sectionCount];
    uvec2 extraBricks[sectionCount];
    uvec4 spriteMasks[maskCount]; // centre, extent, inspected, mean emissive mask
    uint directory[];
};
// The fixed header describes bricks. Large tables live in a runtime-sized
// tail: declaring millions of individual elements is expensive at GL link
// time even for programs that only read the change mask. Units are uints.
const uint tagCount = 1u << 18u;
const uint spriteCount = 1u << 16u;
const uint spriteBase = tagCount;
const uint faceBase = spriteBase + 2u * spriteCount;
const uint previousBase = faceBase + 6u * uint(cellCount);
const uint regionalBase = previousBase + 2u * uint(cellCount);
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
    return regionalBase + 3u * uint(brick_index);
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

float opticalLevel(int id, float game) {
    return defaultMask(id) > 0.0 ? maskLevel(id) : nativeLevel(id, game);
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
    return LampBrick(directory[slot_index], directory[slot_index + 1u], directory[slot_index + 2u]);
}

ivec3 sectionOrigin() {
    return (cameraPositionInt >> 4) - sections / 2;
}

int sectionIndex(ivec3 section_offset) {
    return section_offset.x + sections.x * (section_offset.z + sections.z * section_offset.y);
}

int offsetIndex(ivec3 local_offset) {
    return local_offset.x + 4 * local_offset.z + 16 * local_offset.y;
}

ivec3 worldOffset4(int offset_index) {
    return ivec3(offset_index & 3, offset_index >> 4, (offset_index >> 2) & 3);
}

// An invertible permutation gives an 18-bit slot and an 8-bit tag.
// Retain each source's full level and class. Collisions use the local brick.
uint lampHash(uint addr) {
    return (addr * 2654435769u) & 0x3ffffffu;
}

uint lampTag(int brick_index, int index) {
    return uint(brick_index * 64 + index);
}

uint encode_lamp(int id, uint level, vec3 paint) {
    // Four level bits, eight class bits, RGB444. The low byte of the
    // directory entry remains the collision tag.
    uvec3 packed_color = uvec3(round(clamp(paint, 0.0, 1.0) * 15.0));
    return (level << 20u) | (uint(id & 255) << 12u) | (packed_color.r << 8u) | (packed_color.g << 4u)
           | packed_color.b;
}

int lamp_material(uint lamp_code) {
    return int((lamp_code >> 12u) & 255u);
}

struct RegionalLamp {
    int material;
    float level;
    vec3 tint;
};

RegionalLamp read_lamp(int brick_index, int cell_index, uint representative) {
    uint hash = lampHash(lampTag(brick_index, cell_index));
    uint entry = directory[tagSlot(hash)];
    uint lamp_code = (entry & 255u) == (hash >> 18u) ? entry >> 8u : representative;
    vec3 tint = vec3((uvec3(lamp_code) >> uvec3(8, 4, 0)) & 15u) / 15.0;
    return RegionalLamp(lamp_material(lamp_code), float(lamp_code >> 20u), tint);
}

#ifdef KV_RECORD_LAMPS
float requestMask(vec2 mid, vec2 uv) {
    uvec2 rect = uvec2(packUnorm2x16(mid), packUnorm2x16(2.0 * abs(mid - uv)));
    if (any(equal(rect, uvec2(0u)))) return 0.0;
    uint first = maskSlot(rect);
    for (uint slot_index = 0u; slot_index < 8u; slot_index++) {
        uint slot = (first + slot_index) & (maskCount - 1u);
        uvec4 entry = spriteMasks[slot];
        if (entry.xy == rect) return uintBitsToFloat(entry.w);
        if (entry.x != 0u && entry.x != rect.x) continue;
        uint previous_x = atomicCompSwap(spriteMasks[slot].x, 0u, rect.x);
        if (previous_x != 0u && previous_x != rect.x) continue;
        uint previous_y = atomicCompSwap(spriteMasks[slot].y, 0u, rect.y);
        if (previous_y == 0u || previous_y == rect.y) return 0.0;
    }
    return 0.0;
}

// Sample inside the face, at a level no coarser than its shorter side.
// Only unmapped emitters need atlas colour in the regional directory.
vec3 lampPaint(sampler2D atlas, vec2 mid, vec2 uv, vec3 tint) {
    vec2 span = 2.0 * abs(mid - uv) * textureSize(atlas, 0);
    float lod = clamp(floor(log2(max(1.0, min(span.x, span.y)))) - 1.0, 0.0, float(textureQueryLevels(atlas) - 1));
    vec2 uv_radius = 0.5 * abs(mid - uv);
    vec4 sum = vec4(0.0);
    for (int sample_index = 0; sample_index < 4; sample_index++) {
        vec4 sample_color =
            textureLod(atlas, mid + uv_radius * (2.0 * vec2(sample_index & 1, sample_index >> 1) - 1.0), lod);
        sum += vec4(sample_color.rgb, 1.0) * sample_color.a;
    }
    return sum.rgb / max(sum.a, 1e-5) * tint;
}

void recordLamp(ivec3 block, int id, uint level, vec3 paint) {
    if (level == 0u) return;
    ivec3 section_offset = (block >> 4) - sectionOrigin();
    if (!resident(section_offset, sections)) return;
    int page = sectionIndex(section_offset);
    int brick_offset = offsetIndex((block >> 2) & 3);
    atomicOr(activeBricks[page][brick_offset >> 5], 1u << (brick_offset & 31));
    if (defaultMask(id) > 0.0) atomicOr(extraBricks[page][brick_offset >> 5], 1u << (brick_offset & 31));
    int brick_index = page * 64 + brick_offset;
    uint slot = regionalSlot(brick_index);
    int index = offsetIndex(block & 3);
    if (index < 32)
        atomicOr(directory[slot + 1u], 1u << index);
    else
        atomicOr(directory[slot + 2u], 1u << (index - 32));
    uint hash = lampHash(lampTag(brick_index, index));
    uint lamp_code = encode_lamp(id, level, paint);
    atomicMax(directory[slot], lamp_code);
    atomicMax(directory[tagSlot(hash)], (lamp_code << 8u) | (hash >> 18u));
}
#endif
#endif
