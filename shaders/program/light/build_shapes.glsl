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
bool paint_cutout(uint base, uint face, vec2 uv_min, vec2 uv_max) {
    bool opaque = true;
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

uint next_corner(uint link) {
    return directory[model_slot(link) + 1u];
}

// Sodium stores four consecutive vertices per quad, but a section can start
// at any index in its arena. Merge by layer and index within this block only.
// Runs live in the capture list itself, so models need no fixed face limit.
uint order_corners(uint head, bool detailed, out uint count) {
    count = 0u;
    for (uint link = head; link != 0u; link = next_corner(link)) {
        if (link == incomplete_model) return 0u;
        detailed = detailed || (directory[model_slot(link)] >> 30u) == cutout_layer;
        count++;
    }
    if (!detailed) return 0u;
    for (uint width = 1u; width < count; width *= 2u) {
        uint right = head, tail = 0u;
        while (right != 0u) {
            uint left = right;
            uint left_count = 0u;
            while (left_count < width && right != 0u) {
                right = next_corner(right);
                left_count++;
            }
            uint right_count = width;
            while (left_count != 0u || (right_count != 0u && right != 0u)) {
                bool take_left = right_count == 0u || right == 0u ||
                    (left_count != 0u && directory[model_slot(left)] <= directory[model_slot(right)]);
                uint corner = take_left ? left : right;
                if (take_left) {
                    left = next_corner(left);
                    left_count--;
                } else {
                    right = next_corner(right);
                    right_count--;
                }
                if (tail == 0u) head = corner;
                else directory[model_slot(tail) + 1u] = corner;
                tail = corner;
            }
        }
        directory[model_slot(tail) + 1u] = 0u;
    }
    return head;
}

ivec3 corner_position(uint slot) {
    return ivec3((directory[slot + 2u] >> uvec3(0, 7, 14)) & 127u);
}

struct PanelRange {
    uint first;
    uint count;
    ivec3 lower;
    ivec3 upper;
    bool opaque;
};

// Convert one complete axis-aligned face to the 16³ mask grid. Derive
// bounds from those same quantized planes, including outward rounding.
bool assemble_face(inout uint link, uint base, inout PanelRange panels) {
    uvec4 slots;
    uint key = directory[model_slot(link)];
    for (int corner = 0; corner < 4; ++corner) {
        if (link == 0u) return false;
        uint slot = model_slot(link);
        if (directory[slot] != key + uint(corner)) return false;
        slots[corner] = slot;
        // The two triangles sharing a corner may invoke the vertex shader twice.
        do {
            link = next_corner(link);
        } while (link != 0u && directory[model_slot(link)] == key + uint(corner));
    }
    ivec3 a = corner_position(slots.x), b = corner_position(slots.y);
    ivec3 c = corner_position(slots.z), d = corner_position(slots.w);
    ivec3 lower = min(min(a, b), min(c, d)), upper = max(max(a, b), max(c, d));
    ivec3 normal = ivec3(cross(vec3(c - a), vec3(d - b)));
    if (normal == ivec3(0)) return true;
    int axis = normal.x != 0 ? 0 : normal.y != 0 ? 1 : 2;
    int u = (axis + 1) % 3, v = (axis + 2) % 3;
    ivec3 span = upper - lower;
    if (span[axis] != 0 || abs(normal[axis]) != 2 * span[u] * span[v]) return false;

    uint side = uint(axis * 2 + int(normal[axis] > 0));
    ivec3 lo = lower >> 2, hi = (upper + 3) >> 2;
    uint plane = uint(clamp(((lower[axis] + 2) >> 2) - int(side & 1u), 0, 15));
    uint rect = uint(lo[u] | ((hi[u] - 1) << 4) | (lo[v] << 8) | ((hi[v] - 1) << 12))
                | (plane << 16u) | (side << 20u);
    if ((key >> 30u) == cutout_layer) {
        // Opposite corners give both UV endpoints. The adjacent corner
        // along the first face axis distinguishes swapped texture axes.
        int start = a == lower ? 0 : b == lower ? 1 : c == lower ? 2 : 3;
        int right = (start + ((side & 1u) != 0u ? 1 : 3)) & 3;
        vec2 from = unpackUnorm2x16(directory[slots[start] + 3u]);
        vec2 to = unpackUnorm2x16(directory[slots[(start + 2) & 3] + 3u]);
        vec2 du = unpackUnorm2x16(directory[slots[right] + 3u]) - from;
        if (abs(du.y) > abs(du.x)) rect |= 1u << 25u;
        panels.opaque = paint_cutout(base, rect, from, to) && panels.opaque;
    } else {
        paint_face(base, rect);
    }
    lo[axis] = hi[axis] = int(plane + (side & 1u));
    panels.lower = min(panels.lower, lo);
    panels.upper = max(panels.upper, hi);
    directory[panels.first + panels.count++] = rect;
    return true;
}

// A zero handle keeps the cell's original bounds. Never publish a partial
// mask when a model has unrepresentable faces or either pool is exhausted.
uint build_shape(uint head, uvec2 voxel, uint kind, out uint signature) {
    signature = 0u;
    if (kind != KV_PARTIAL || head == 0u) return 0u;
    uint count;
    uint record = order_corners(head, has_detail(voxel), count);
    if (record == 0u) return 0u;

    uint handle = atomicAdd(mask_count, 1u) + 1u;
    uint base = mask_offset(handle);
    if (base + mask_stride > uint(directory.length())) return 0u;
    for (uint word = 0u; word < mask_words; word++) directory[base + word] = 0u;
    uint first = panel_base + atomicAdd(panel_count, count / 4u);
    PanelRange panels = PanelRange(first, 0u, ivec3(16), ivec3(0), true);
    while (record != 0u)
        if (!assemble_face(record, base, panels)) return 0u;
    if (panels.count == 0u) return 0u;
    directory[base + mask_words] = panels.first;
    directory[base + mask_words + 1u] = panels.opaque ? panels.count : 0u;
    // Each coordinate includes both block boundaries [0, 16].
    uvec3 bounds = (uvec3(panels.lower) | (uvec3(panels.upper) << 15u)) << uvec3(0, 5, 10);
    directory[base + mask_words + 2u] = bounds.x | bounds.y | bounds.z;
    // The allocator order can change each frame. Cache validity follows geometry.
    signature = 2166136261u;
    for (uint word = 0u; word < mask_words; word++)
        signature = (signature ^ directory[base + word]) * 16777619u;
    return handle;
}
