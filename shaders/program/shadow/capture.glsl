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
