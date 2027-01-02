#include "/lib/world/panels.glsl"
#include "/lib/world/face_material.glsl"

uniform sampler2D blockAtlas;

// Neighbours can hide all but the top of a slab. Its zero measured
// thickness would make voxel_kind fall back to a full cube. A single
// inset face spans both ends of two axes and one interior coordinate
// on the third (2 + 2 + 1 bits). This works in any orientation.
uint complete_model_bounds(ivec3 cell, uint captured) {
    if (bitCount(captured & model_bits) != 5) return captured;
    const int last_plane = model_axis_bits - 1;
    const uint both_ends = (1u << last_plane) | 1u;
    uvec3 axes = unpack_model_axes(captured);
    bvec3 full = equal(axes, uvec3(both_ends));
    if (int(full.x) + int(full.y) + int(full.z) != 2) return captured;
    int axis = !full.x ? 0 : !full.y ? 1 : 2;
    if ((axes[axis] & both_ends) != 0u) return captured;

    // Extend behind the outward normal only when the face is one-sided.
    bool faces_negative = directory[face_address(cell, 2 * axis)] != 0u;
    bool faces_positive = directory[face_address(cell, 2 * axis + 1)] != 0u;
    if (faces_negative == faces_positive) return captured;
    int hidden_plane = faces_positive ? 0 : last_plane;
    return captured | model_plane_bit(axis, hidden_plane);
}

// Occupancy uses one bit per subcell. A word contains two X rows.
// Panel coordinates are inclusive, so a row ending at 15 uses bit 15.
void paint_face(uint mask_address, ModelPanel panel) {
    uint axis = panel.side >> 1u;
    uvec3 first = panel_point(axis, panel.layer, panel.first);
    uvec3 last = panel_point(axis, panel.layer, panel.last);
    uint row_bits = (2u << last.x) - (1u << first.x);
    for (uint slice = first.z; slice <= last.z; ++slice) {
        uint slice_address = mask_address + 8u * slice;
        for (uint row = first.y; row <= last.y; ++row)
            directory[slice_address + (row >> 1u)] |= row_bits << (16u * (row & 1u));
    }
}

// Emit runs of opaque texels. One transparent texel requires ray queries
// for the entire model, but the remaining faces still need painting.
bool paint_cutout(uint mask_address, ModelPanel panel, vec2 uv_start, vec2 uv_end, bool swap_axes) {
    bool opaque = true;
    vec2 size = vec2(panel.last - panel.first + 1u);
    for (uint row = panel.first.y; row <= panel.last.y; ++row) {
        uint run_start = panel.first.x;
        // The extra column closes a run that reaches the right edge.
        for (uint column = panel.first.x; column <= panel.last.x + 1u; ++column) {
            if (column <= panel.last.x) {
                vec2 relative = (vec2(column, row) + 0.5 - vec2(panel.first)) / size;
                vec2 uv = mix(uv_start, uv_end, swap_axes ? relative.yx : relative);
                if (textureLod(blockAtlas, uv, 0.0).a >= 0.1) continue;
                opaque = false;
            }
            if (run_start < column) {
                ModelPanel run = ModelPanel(panel.side, panel.layer, uvec2(run_start, row), uvec2(column - 1u, row));
                paint_face(mask_address, run);
            }
            run_start = column + 1u;
        }
    }
    return opaque;
}

// Sodium stores four consecutive vertices per quad, but a section can start
// at any index in its arena. Merge by layer and index within this block only.
// Runs live in the capture list itself, so models need no fixed face limit.
uint order_corners(uint head, bool needs_mask, out uint count) {
    count = 0u;
    for (uint link = head; link != 0u; link = next_corner(link)) {
        if (link == incomplete_model) return 0u;
        needs_mask = needs_mask || corner_layer(corner_address(link)) == cutout_layer;
        count++;
    }
    if (!needs_mask) return 0u;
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
                    (left_count != 0u && directory[corner_address(left)] <= directory[corner_address(right)]);
                uint corner = take_left ? left : right;
                if (take_left) {
                    left = next_corner(left);
                    left_count--;
                } else {
                    right = next_corner(right);
                    right_count--;
                }
                if (tail == 0u) head = corner;
                else directory[corner_address(tail) + corner_link_word] = corner;
                tail = corner;
            }
        }
        directory[corner_address(tail) + corner_link_word] = 0u;
    }
    return head;
}


// Accept only a complete quad. The two triangles sharing a corner can
// invoke the same vertex twice, so skip repeated keys before advancing.
bool read_quad(inout uint link, out uvec4 addresses) {
    uint first_key = directory[corner_address(link)];
    for (int corner = 0; corner < 4; ++corner) {
        if (link == 0u) return false;
        uint key = first_key + uint(corner);
        addresses[corner] = corner_address(link);
        if (directory[addresses[corner]] != key) return false;
        do {
            link = next_corner(link);
        } while (link != 0u && directory[corner_address(link)] == key);
    }
    return true;
}

// The cross product of the diagonals measures twice the face area.
// Only an axis-aligned rectangle can fill its projected bounding box.
bool assemble_face(uvec4 corners, uint mask_address, inout PanelRange panels, inout bool opaque) {
    ivec3 first = corner_position(corners.x);
    ivec3 second = corner_position(corners.y);
    ivec3 third = corner_position(corners.z);
    ivec3 fourth = corner_position(corners.w);
    ivec3 lower = min(min(first, second), min(third, fourth));
    ivec3 upper = max(max(first, second), max(third, fourth));
    ivec3 normal = ivec3(cross(vec3(third - first), vec3(fourth - second)));
    if (normal == ivec3(0)) return true;
    int axis = normal.x != 0 ? 0 : normal.y != 0 ? 1 : 2;
    int horizontal = (axis + 1) % 3, vertical = (axis + 2) % 3;
    ivec3 span = upper - lower;
    if (span[axis] != 0 || abs(normal[axis]) != 2 * span[horizontal] * span[vertical]) return false;

    // Convert Iris units (1/64) to subcells (1/16). Round the transverse
    // edges outward and put thickness on the inside of the face.
    uint side = uint(axis * 2 + int(normal[axis] > 0));
    uint layer = uint(clamp(((lower[axis] + 2) >> 2) - int(side & 1u), 0, 15));
    uvec3 lower_edge = uvec3(lower >> 2);
    uvec3 upper_edge = uvec3((upper + 3) >> 2);
    ModelPanel panel = ModelPanel(side, layer, uvec2(lower_edge[horizontal], lower_edge[vertical]),
                                 uvec2(upper_edge[horizontal], upper_edge[vertical]) - 1u);

    if (corner_layer(corners.x) == cutout_layer) {
        // Opposite corners give the UV endpoints. The adjacent corner
        // along the horizontal face axis reveals a rotated sprite.
        int start = first == lower ? 0 : second == lower ? 1 : third == lower ? 2 : 3;
        int right = (start + ((side & 1u) != 0u ? 1 : 3)) & 3;
        vec2 uv_start = corner_uv(corners[start]);
        vec2 uv_end = corner_uv(corners[(start + 2) & 3]);
        vec2 edge = corner_uv(corners[right]) - uv_start;
        bool face_opaque = paint_cutout(mask_address, panel, uv_start, uv_end, abs(edge.y) > abs(edge.x));
        opaque = opaque && face_opaque;
    } else {
        paint_face(mask_address, panel);
    }
    lower_edge[axis] = upper_edge[axis] = panel_plane(panel);
    panels.lower = min(panels.lower, lower_edge);
    panels.upper = max(panels.upper, upper_edge);
    directory[panels.first + panels.count++] = encode_panel(panel);
    return true;
}

// A zero handle keeps the cell's original bounds. Never publish a partial
// mask when a model has unrepresentable faces or either pool is exhausted.
uint build_shape(uint head, uvec2 voxel, uint kind, out uint signature) {
    signature = 0u;
    if (kind != KV_PARTIAL || head == 0u) return 0u;
    uint vertex_count;
    uint link = order_corners(head, has_detail(voxel), vertex_count);
    if (link == 0u) return 0u;

    uint handle = atomicAdd(shape_mask_count, 1u) + 1u;
    uint mask_address = mask_offset(handle);
    if (mask_address + mask_stride > uint(directory.length())) return 0u;
    for (uint word = 0u; word < mask_words; word++) directory[mask_address + word] = 0u;
    uint first_panel = panel_base + atomicAdd(panel_count, vertex_count / 4u);
    PanelRange panels = PanelRange(first_panel, 0u, uvec3(16), uvec3(0));
    bool opaque = true;
    while (link != 0u) {
        uvec4 corners;
        if (!read_quad(link, corners)) return 0u;
        if (!assemble_face(corners, mask_address, panels, opaque)) return 0u;
    }
    if (panels.count == 0u) return 0u;
    if (!opaque) panels.count = 0u;
    store_panel_range(mask_address, panels);

    // The allocator order can change each frame. Cache validity follows geometry.
    signature = 2166136261u;
    for (uint word = 0u; word < mask_words; word++)
        signature = (signature ^ directory[mask_address + word]) * 16777619u;
    return handle;
}
