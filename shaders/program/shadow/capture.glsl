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
    directory[slot + 1u] = atomicExchange(directory[address], index + 1u);
    directory[slot + 2u] = encode_corner_position(position);
    if (terrain_layer == cutout_layer) directory[slot + 3u] = packUnorm2x16(uv);
}

// The zero rectangle is the empty slot. Compare both words so cropped
// quads with the same centre never borrow another face's UV extent.
void recordFace(ivec3 cell, vec3 face_normal, vec3 tangent, float hand, vec2 mid, vec2 span, vec3 tint) {
    uint center = packUnorm2x16(mid), size = packUnorm2x16(span);
    if (center == 0u || size == 0u) return;
    uint hash = (center * 2654435769u) ^ (size * 2246822519u);
    uint first = (hash ^ (hash >> 16u)) & (spriteCount - 1u);
    uint face_attributes = encode_face_attributes(tint, tangent, hand);
    for (uint probe = 0u; probe < 16u; probe++) {
        uint slot = (first + probe) & (spriteCount - 1u);
        if (slot == 0u) continue;
        uint address = spriteSlot(slot);
        uint previous_center = atomicCompSwap(directory[address], 0u, center);
        if (previous_center != 0u && previous_center != center) continue;
        uint previous_size = atomicCompSwap(directory[address + 1u], 0u, size);
        if (previous_size != 0u && previous_size != size) continue;
        atomicMax(directory[faceSlot(cell, face_normal)], face_attributes | slot);
        return;
    }
    // Under cache pressure the ordinary voxel albedo remains valid.
}
