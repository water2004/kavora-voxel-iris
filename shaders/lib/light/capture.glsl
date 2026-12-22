// The zero rectangle is the empty slot. Compare both words so cropped
// quads with the same centre never borrow another face's UV extent.
void recordFace(ivec3 cell, vec3 n, vec3 t, float hand, vec2 mid, vec2 span, vec3 tint) {
    uint center = packUnorm2x16(mid), size = packUnorm2x16(span);
    if (center == 0u || size == 0u) return;
    uint hash = (center*2654435769u)^(size*2246822519u);
    uint first = (hash^(hash>>16u))&(spriteCount-1u);
    vec3 a = abs(t);
    uint axis = a.y>max(a.x, a.z)?1u:a.x>a.z?0u:2u;
    uvec3 rgb = uvec3(round(clamp(tint, 0.0, 1.0)*15.0));
    uint frame = axis*2u+uint(t[axis]>0.0)+8u*uint(hand>0.0);
    uint info = (rgb.r<<28u)|(rgb.g<<24u)|(rgb.b<<20u)|(frame<<16u);
    for (uint probe = 0u; probe<16u; probe++) {
        uint slot = (first+probe)&(spriteCount-1u);
        if (slot == 0u) continue;
        uint address = spriteSlot(slot);
        uint c = atomicCompSwap(directory[address], 0u, center);
        if (c != 0u && c != center) continue;
        uint s = atomicCompSwap(directory[address+1u], 0u, size);
        if (s != 0u && s != size) continue;
        atomicMax(directory[faceSlot(cell, n)], info|slot);
        return;
    }
    // Under cache pressure the ordinary voxel albedo remains valid.
}
