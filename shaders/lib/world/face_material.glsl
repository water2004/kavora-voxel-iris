#ifndef KV_FACE_MATERIAL
#define KV_FACE_MATERIAL
#include "/lib/world/directory.glsl"
#include "/lib/surface/sprite.glsl"

uvec2 face_sprite(uint face_reference) {
    return directory_pair(sprite_address(face_reference & (sprite_slot_count - 1u)));
}

uint sprite_bucket(uvec2 rect, uint capacity) {
    uint rect_hash = rect.x * 2654435769u ^ rect.y * 2246822519u;
    return (rect_hash ^ (rect_hash >> 16u)) & (capacity - 1u);
}

// The high byte distinguishes a pending inspection (0) from a uniform
// or a varying mask. Zero coverage alone cannot make this distinction.
struct EmissionProfile {
    vec3 paint;
    float coverage;
    bool varying_mask;
};

uvec2 pack_emission_profile(vec3 paint, float coverage, bool varying_mask) {
    uint state = varying_mask ? 2u : 1u;
    return uvec2(packUnorm4x8(vec4(paint, 0.0)) | (state << 24u), floatBitsToUint(coverage));
}

EmissionProfile unpack_emission_profile(uvec2 words) {
    return EmissionProfile(unpackUnorm4x8(words.x).rgb, uintBitsToFloat(words.y), (words.x >> 24u) == 2u);
}

const uint mask_probe_limit = 8u;

uint emission_slot(uvec2 rect) {
    uint first = sprite_bucket(rect, emission_mask_capacity);
    for (uint slot_index = 0u; slot_index < mask_probe_limit; slot_index++) {
        uint slot = (first + slot_index) & (emission_mask_capacity - 1u);
        uvec4 entry = emission_masks[slot];
        if (entry.x == 0u) break;
        if (entry.xy == rect) return slot;
    }
    return emission_mask_capacity;
}

// Ties use the same axis in the capture and the optical trace.
int dominant_face_axis(vec3 direction) {
    vec3 magnitude = abs(direction);
    if (magnitude.y > max(magnitude.x, magnitude.z)) return 1;
    return magnitude.x > magnitude.z ? 0 : 2;
}

// The same unmodified atlas rectangle can be shared by many blocks.
// A reference also carries that face's tint and its tangent frame.
uint face_address(ivec3 cell, int side) {
    return face_table_base + uint(flatten(cell.xzy, voxel_extent.xz) + voxel_count * side);
}

uint face_address(ivec3 cell, vec3 face_normal) {
    int axis = dominant_face_axis(face_normal);
    return face_address(cell, axis * 2 + int(face_normal[axis] > 0.0));
}

// The sprite slot occupies the low 16 bits. Store the signed tangent axis
// and handedness so secondary hits can reconstruct the original UV frame.
uint encode_face_attributes(vec3 tint, vec3 tangent, float handedness) {
    uint axis = uint(dominant_face_axis(tangent));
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

#endif
