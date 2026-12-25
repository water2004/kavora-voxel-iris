// Each captured face is a rectangle in 1/16 block units. Fill the surface
// on the inside of the plane so touching cells do not gain an extra layer.
uint span_bits(uint first, uint last) {
    return ((2u << last) - 1u) ^ ((1u << first) - 1u);
}

void paint_rows(uint base, uvec2 lower, uvec2 upper) {
    uint bits = span_bits(lower.x, upper.x);
    for (uint row = lower.y; row <= upper.y; row++)
        directory[base + (row >> 1u)] |= bits << (16u * (row & 1u));
}

void paint_face(uint base, uint face) {
    uint axis = (face >> 21u) & 3u;
    uint depth = (face >> 16u) & 15u;
    uvec4 rect = (uvec4(face) >> uvec4(0, 4, 8, 12)) & 15u;
    uvec3 lower = uvec3(depth, rect.x, rect.z);
    uvec3 upper = uvec3(depth, rect.y, rect.w);
    lower = axis == 0u ? lower : axis == 1u ? lower.zxy : lower.yzx;
    upper = axis == 0u ? upper : axis == 1u ? upper.zxy : upper.yzx;
    for (uint z = lower.z; z <= upper.z; z++)
        paint_rows(base + 8u * z, lower.xy, upper.xy);
}

uniform sampler2D blockAtlas;

// Only cutout geometry needs alpha. Store contiguous opaque runs using
// the same rasterizer as solid faces, once per captured face, not per ray.
bool paint_cutout(uint base, uint slot, uint face) {
    bool opaque = true;
    vec2 uv_min = unpackUnorm2x16(directory[slot + 2u]);
    vec2 uv_max = unpackUnorm2x16(directory[slot + 3u]);
    uvec4 rect = (uvec4(face) >> uvec4(0, 4, 8, 12)) & 15u;
    vec2 size = vec2(rect.yw - rect.xz + 1u);
    for (uint row = rect.z; row <= rect.w; row++) {
        uint start = rect.x;
        for (uint column = rect.x; column <= rect.y + 1u; column++) {
            vec2 relative = (vec2(column, row) + 0.5 - vec2(rect.xz)) / size;
            if ((face & (1u << 25u)) != 0u) relative = relative.yx;
            if (column <= rect.y && textureLod(blockAtlas, mix(uv_min, uv_max, relative), 0.0).a >= 0.1)
                continue;
            if (column <= rect.y) opaque = false;
            if (start < column)
                paint_face(base, (face & 0xffff0000u) | start | ((column - 1u) << 4u) | (row * 0x1100u));
            start = column + 1u;
        }
    }
    return opaque;
}

// A zero handle keeps the cell's original bounds. Never publish a partial
// mask when a model has unrepresentable faces or either pool is exhausted.
uint build_shape(uint head, uvec2 voxel, uint kind, out uint signature) {
    signature = 0u;
    uint record = head & face_index_mask;
    if (kind != KV_PARTIAL || record == 0u || (head & unsupported_shape) != 0u) return 0u;
    if (!has_detail(voxel) && (head & cutout_shape) == 0u) return 0u;

    uint handle = atomicAdd(mask_count, 1u) + 1u;
    uint base = mask_offset(handle);
    if (base + mask_stride > uint(directory.length())) return 0u;
    for (uint word = 0u; word < mask_words; word++) directory[base + word] = 0u;
    // Outer faces of complete cubes use flags instead of consuming the face pool.
    for (uint full_sides = (head >> 25u) & 63u; full_sides != 0u; full_sides &= full_sides - 1u) {
        uint side = uint(findLSB(full_sides));
        paint_face(base, (side << 20u) | ((side & 1u) * 0xf0000u) | 0xf0f0u);
    }
    bool opaque = true;
    while (record != 0u) {
        uint slot = face_base + face_words * (record - 1u);
        uint face = directory[slot];
        if ((face & (1u << 24u)) != 0u) opaque = paint_cutout(base, slot, face) && opaque;
        else paint_face(base, face);
        record = directory[slot + 1u];
    }
    directory[base + mask_words] = opaque ? head : 0u;
    // The allocator order can change each frame. Cache validity follows geometry.
    signature = 2166136261u;
    for (uint word = 0u; word < mask_words; word++)
        signature = (signature ^ directory[base + word]) * 16777619u;
    return handle;
}
