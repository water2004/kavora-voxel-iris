#include "/lib/light/lamp_cluster.glsl"
#include "/lib/light/prepared_lamp.glsl"
#include "/lib/light/shaft.glsl"

// Bound a beam from every point in the receiving voxel to the whole
// source. A proof can skip detailed visibility rays per pixel.
const uint TRACE_BEAM = 0u;
const uint CLEAR_BEAM = 1u;
const uint BLOCKED_BEAM = 2u;

uint classify_beam(ivec3 receiver, ivec3 target, LampGeometry shape) {
    if (receiver == target) return CLEAR_BEAM;
    float source_inset = emitter_inset(shape);
    LampShaft shaft = lamp_shaft(target - receiver, source_inset);
    bool open = true;
    for (int slab = 0; slab <= shaft.length_cells; slab++) {
        ivec2 first_cell, last_cell;
        shaft_bounds(shaft, slab, first_cell, last_cell);
        // At the selected depth every ray is inside the slab.
        // Blocking this smaller rectangle proves a fully opaque beam.
        float slab_fraction = float(slab) / float(shaft.length_cells);
        ivec2 blocking_min = ivec2(floor((shaft.span + source_inset) * slab_fraction + 0.00001));
        ivec2 blocking_max = ivec2(ceil((shaft.span - source_inset) * slab_fraction - 0.00001));
        bool blocked = slab < shaft.length_cells;
        for (int row = first_cell.y; row <= last_cell.y; row++) {
            for (int column = first_cell.x; column <= last_cell.x; column++) {
                ivec3 obstacle = receiver + shaft_offset(shaft, slab, row, column);
                if (obstacle == target) continue;
                uint kind = kind_at(obstacle);
                bool solid = kind == KV_SOLID;
                if (blocks_lamp(kind)) open = false;
                if (!solid && column >= blocking_min.x && column <= blocking_max.x
                    && row >= blocking_min.y && row <= blocking_max.y)
                    blocked = false;
            }
        }
        if (blocked) return BLOCKED_BEAM;
    }
    return open ? CLEAR_BEAM : TRACE_BEAM;
}

// Bin only source identities. Receiver-specific BRDF, falloff, and
// visibility still use the exact emitter coordinates at the pixel.
void bin_lamp(int address, int ordinal, ivec3 receiver, ivec3 lamp, inout uvec2 slots,
              inout uvec2 directions[cluster_masks]) {
    int component = (ordinal >> 1) & 1;
    uint offset = cluster_offset(receiver, lamp);
    if ((ordinal & 1) == 0) slots[component] = offset;
    else slots[component] |= offset << 16u;
    if ((ordinal & 3) == 3) probeData[address + cluster_masks + ordinal / 4] = slots;

    uvec2 bit = uvec2(ordinal < 32, ordinal >= 32) << (ordinal & 31);
    directions[0] |= bit;
    for (int axis = 0; axis < 3; ++axis) {
        if (lamp[axis] >= receiver[axis]) directions[1 + 2 * axis] |= bit;
        if (lamp[axis] <= receiver[axis]) directions[2 + 2 * axis] |= bit;
    }
}

BeamMasks classify_lamps(ivec3 cell, uint receiver_kind, int cluster) {
    BeamMasks masks = BeamMasks(0u, 0u);
    int tile = receiver_tile_index(vec3(cell) + 0.5);
    int count = int(lamp_tiles[tile].source_count);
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
    // Keep only conclusive proofs in the spare bits of the existing
    // lobes. A missing proof, including a lamp beyond the mask, is unknown.
    LampCursor cursor = begin_lamps(tile, count);
    ivec3 lamp;
    uint lamp_bit;
    uvec2 slots = uvec2(0);
    uvec2 directions[cluster_masks];
    for (int side = 0; side < cluster_masks; ++side) directions[side] = uvec2(0);
    while (next_lamp(cursor, tile, count, cell, lamp, lamp_bit)) {
        if (count > sparse_lamp_capacity) {
            if (cursor.next_ordinal > cluster_capacity) return masks;
            bin_lamp(cluster, cursor.next_ordinal - 1, cell, lamp, slots, directions);
        }
        if (lamp_bit == 0u) continue;
        vec3 delta = vec3(lamp - cell);
        if (dot(delta, delta) > 15.0 * 15.0) continue;
        BlockLamp source = prepared_lamp(lamp).source;
        uint code = classify_beam(cell, lamp, source.shape);
        if (code == CLEAR_BEAM) masks.clear_path |= lamp_bit;
        if (code == BLOCKED_BEAM) masks.opaque |= lamp_bit;
    }
    if (count > sparse_lamp_capacity) {
        if ((cursor.next_ordinal & 3) != 0) probeData[cluster + cluster_masks + cursor.next_ordinal / 4] = slots;
        for (int side = 0; side < cluster_masks; ++side) probeData[cluster + side] = directions[side];
    }
    return masks;
}
