#include "/lib/world/face_material.glsl"

// Gather rest positions in Iris's 1/64 block units. Every vertex of a
// terrain quad belongs to one block and one render layer. Prepare owns
// assembly, so a vertex never waits for its neighbours to run.
void record_corner(ivec3 cell, vec3 offset_to_center, vec2 uv) {
    uint address = cell_geometry_address(cell);
    ivec3 position = ivec3(round(32.0 - offset_to_center));
    if (any(greaterThan(uvec3(position), uvec3(64u)))) {
        atomicExchange(directory[address], incomplete_model);
        return;
    }
    uint index = atomicAdd(corner_count, 1u);
    if (index >= corner_capacity) {
        atomicExchange(directory[address], incomplete_model);
        return;
    }
    uint slot = corner_address(index + 1u);
    directory[slot] = (terrain_layer << corner_layer_shift) | uint(gl_VertexID);
    directory[slot + corner_link_word] = atomicExchange(directory[address], index + 1u);
    directory[slot + corner_position_word] = encode_corner_position(position);
    if (terrain_layer == cutout_layer) directory[slot + corner_uv_word] = packUnorm2x16(uv);
}

// The zero rectangle is the empty slot. Compare both words so cropped
// quads with the same centre never borrow another face's UV extent.
void record_face(ivec3 cell, vec3 face_normal, vec3 tangent, float handedness,
                 vec2 sprite_center, vec2 sprite_size, vec3 tint) {
    uvec2 rect = sprite_rectangle(sprite_center, sprite_size);
    if (any(equal(rect, uvec2(0u)))) return;
    uint first = sprite_bucket(rect, sprite_slot_count);
    uint face_attributes = encode_face_attributes(tint, tangent, handedness);
    for (uint probe = 0u; probe < 16u; probe++) {
        uint slot = (first + probe) & (sprite_slot_count - 1u);
        if (slot == 0u) continue;
        uint address = sprite_address(slot);
        uint previous_center = atomicCompSwap(directory[address], 0u, rect.x);
        if (previous_center != 0u && previous_center != rect.x) continue;
        uint previous_size = atomicCompSwap(directory[address + 1u], 0u, rect.y);
        if (previous_size != 0u && previous_size != rect.y) continue;
        atomicMax(directory[face_address(cell, face_normal)], face_attributes | slot);
        return;
    }
    // Under cache pressure the ordinary voxel albedo remains valid.
}
