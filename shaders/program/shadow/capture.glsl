// The zero rectangle is the empty slot. Compare both words so cropped
// quads with the same centre never borrow another face's UV extent.
void recordFace(ivec3 cell, vec3 face_normal, vec3 tangent, float hand, vec2 mid, vec2 span, vec3 tint) {
    uint center = packUnorm2x16(mid), size = packUnorm2x16(span);
    if (center == 0u || size == 0u) return;
    uint hash = (center * 2654435769u) ^ (size * 2246822519u);
    uint first = (hash ^ (hash >> 16u)) & (spriteCount - 1u);
    vec3 absolute_tangent = abs(tangent);
    uint axis = absolute_tangent.y > max(absolute_tangent.x, absolute_tangent.z) ? 1u
                : absolute_tangent.x > absolute_tangent.z                        ? 0u
                                                                                 : 2u;
    uvec3 rgb = uvec3(round(clamp(tint, 0.0, 1.0) * 15.0));
    uint frame = axis * 2u + uint(tangent[axis] > 0.0) + 8u * uint(hand > 0.0);
    uint info = (rgb.r << 28u) | (rgb.g << 24u) | (rgb.b << 20u) | (frame << 16u);
    for (uint probe = 0u; probe < 16u; probe++) {
        uint slot = (first + probe) & (spriteCount - 1u);
        if (slot == 0u) continue;
        uint address = spriteSlot(slot);
        uint previous_center = atomicCompSwap(directory[address], 0u, center);
        if (previous_center != 0u && previous_center != center) continue;
        uint previous_size = atomicCompSwap(directory[address + 1u], 0u, size);
        if (previous_size != 0u && previous_size != size) continue;
        atomicMax(directory[faceSlot(cell, face_normal)], info | slot);
        return;
    }
    // Under cache pressure the ordinary voxel albedo remains valid.
}
