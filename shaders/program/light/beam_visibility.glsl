// Bound a beam from every point in the receiving voxel to the whole
// source. A proof can skip detailed visibility rays per pixel.
const uint TRACE_BEAM = 0u;
const uint CLEAR_BEAM = 1u;
const uint BLOCKED_BEAM = 2u;
const uint CUBES_ONLY = 3u;

uint classify_beam(ivec3 receiver, ivec3 target, uint emitter_kind, int base, inout int next_word) {
    ivec3 delta = target - receiver;
    ivec3 absolute_delta = abs(delta);
    int count = max(absolute_delta.x, max(absolute_delta.y, absolute_delta.z));
    if (count <= 0) return CLEAR_BEAM;
    int axis = absolute_delta.x == count ? 0 : absolute_delta.y == count ? 1 : 2;
    vec2 span = vec2(axis == 0 ? absolute_delta.yz : axis == 1 ? absolute_delta.xz : absolute_delta.xy);
    ivec3 cell_step = sign(delta);
    // Inset of the source in its cell, including its offset along Y.
    // A luminous cube reaches the face plane along every viewing axis.
    float source_inset = emitter_kind == KV_SOLID ? 0.0 : 0.499 - emitterRadius(emitter_kind) - emitterRise(emitter_kind);
    float slab_count = float(count);
    // Sweep from the full receiver cell to the smaller emitter. At each
    // slab along the longest axis, these slopes bound the other two axes.
    vec2 lower_slope = (span + source_inset) / (slab_count - source_inset);
    vec2 upper_slope = max(vec2(0.0), span - source_inset) / (slab_count + source_inset);
    bool open = true;
    bool cacheable = emitter_kind == KV_SOLID && next_word > 0;
    for (int slab = 0; slab <= count; slab++) {
        ivec2 first_cell = ivec2(floor(lower_slope * float(max(0, slab - 1)) + 0.00001));
        ivec2 last_cell = min(ivec2(span), ivec2(ceil(upper_slope * float(slab + 1) - 0.00001)));
        // At the selected depth every ray is inside the slab.
        // Blocking this smaller rectangle proves a fully opaque beam.
        float slab_fraction = float(slab) / slab_count;
        ivec2 blocking_min = ivec2(floor((span + source_inset) * slab_fraction + 0.00001));
        ivec2 blocking_max = ivec2(ceil((span - source_inset) * slab_fraction - 0.00001));
        bool blocked = slab < count;
        for (int row = first_cell.y; row <= last_cell.y; row++) {
            for (int column = first_cell.x; column <= last_cell.x; column++) {
                ivec3 cell_offset = axis == 0   ? ivec3(slab, column, row)
                                    : axis == 1 ? ivec3(column, slab, row)
                                                : ivec3(column, row, slab);
                if (cell_offset == absolute_delta) continue;
                // Both endpoints belong to the resident grid. Every cell
                // in this sweep lies inside their axis-aligned bounds.
                ivec3 obstacle = receiver + cell_offset * cell_step;
                uint kind = kind_at(obstacle);
                bool solid = kind == KV_SOLID;
                if (blocks_lamp(kind)) {
                    open = false;
                    cacheable = cacheable && (solid || kind == KV_GLASS) && next_word < 2 * lamp_pairs_per_probe;
                    if (cacheable) store_geometry(base, next_word++, obstacle, kind);
                }
                if (!solid && column >= blocking_min.x && column <= blocking_max.x
                    && row >= blocking_min.y && row <= blocking_max.y)
                    blocked = false;
            }
        }
        if (blocked) return BLOCKED_BEAM;
    }
    return open ? CLEAR_BEAM : cacheable ? CUBES_ONLY : TRACE_BEAM;
}

BeamMasks classify_lamps(ivec3 cell, uint receiver_kind, int list_base) {
    BeamMasks masks = BeamMasks(0u, 0u, 0u);
    int tile = lightTile(vec3(cell) + 0.5);
    int count = int(lights[tile]);
    if (count == 0) return masks;
    vec3 origin = vec3(cell) + 0.5 - eyePoint();
    vec4 clip = gbufferProjection * gbufferModelView * vec4(origin, 1.0);
    if (max(abs(clip.x), abs(clip.y)) > clip.w + 2.9 || dot(origin, origin) > 26.0 * 26.0) return masks;
    // Deep air cells rarely host a surface. Omitting them, like
    // omitting off-screen cells, always retains the exact pixel path.
    if (dot(origin, origin) > 25.0 && receiver_kind == KV_AIR) {
        int face_index = 0;
        for (; face_index < 6; face_index++) {
            ivec3 cell_step = ivec3(0);
            cell_step[face_index >> 1] = (face_index & 1) * 2 - 1;
            if (kind_at(cell + cell_step) != KV_AIR) break;
        }
        if (face_index == 6) return masks;
    }
    bool dense = count > DETAIL_LIMIT;
    int next_word = dense ? 0 : count;
    LampCursor cursor = beginLamps(tile, count);
    ivec3 lamp;
    uint lamp_bit;
    while (nextLamp(cursor, tile, count, cell, lamp, lamp_bit)) {
        // Small tiles already have an exact list. For crowded tiles keep
        // the same order as the brick walk, including fully occluded lights.
        // On overflow the header stays zero and pixels walk all bricks.
        if (cursor.index > lamp_list_capacity) return masks;
        uint emitter_kind = kind_at(lamp);
        if (dense) store_geometry(list_base, cursor.index, lamp, emitter_kind);
        if (lamp_bit == 0u) continue;
        ivec3 cell_distance = abs(lamp - cell);
        if (dot(vec3(cell_distance), vec3(cell_distance)) > 15.0 * 15.0) continue;
        int end = next_word;
        uint code = classify_beam(cell, lamp, emitter_kind, list_base, end);
        if (code == CLEAR_BEAM)
            masks.clear_path |= lamp_bit;
        else if (code == BLOCKED_BEAM)
            masks.opaque |= lamp_bit;
        else if (code == CUBES_ONLY) {
            store_obstacle_range(list_base, cursor.index - 1, next_word, end);
            next_word = end;
            masks.cubes_only |= lamp_bit;
        }
    }
    if (dense) probeData[list_base].x = uint(cursor.index + 1);
    return masks;
}
