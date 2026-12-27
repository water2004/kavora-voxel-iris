#include "/lib/light/field.glsl"
// Each workgroup owns one 8³ receiver tile. Its Z lanes split the height
// of each XZ column, sharing the same sorted source list.
const uint column_count = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
const uint tile_lanes = column_count * gl_WorkGroupSize.z;
const int slice_height = 8 / int(gl_WorkGroupSize.z);
const int bricks_per_lane = (candidate_bricks + int(tile_lanes) - 1) / int(tile_lanes);
shared uint offsets[tile_lanes];
shared uint water_paths[column_count];
shared uint occupied[candidate_bricks];
shared uint count;
shared uint dirty;
const uint update_water_paths = 8u;

void collect(ivec3 base, uint lane) {
    uint bits = 0u;
    for (int lane_offset = 0; lane_offset < bricks_per_lane; lane_offset++) {
        int brick_index = int(lane) * bricks_per_lane + lane_offset;
        if (brick_index >= candidate_bricks) break;
        ivec3 brick_position = sourceBrick(base, brick_index);
        if (!worldContains(brick_position)) continue;
        uvec2 mask = worldPointMask(brick_position);
        if ((mask.x | mask.y) != 0u) bits |= 1u << lane_offset;
    }
    offsets[lane] = bitCount(bits);
    barrier();
    // Deterministic scan. The per-pixel visibility byte and its source
    // order must agree on every replay, including after a window scroll.
    if (lane == 0u) {
        uint sum = 0u;
        for (uint brick_index = 0u; brick_index < tile_lanes; brick_index++) {
            uint write_offset = offsets[brick_index];
            offsets[brick_index] = sum;
            sum += write_offset;
        }
        count = sum;
    }
    barrier();
    uint write_index = offsets[lane];
    while (bits != 0u) {
        occupied[write_index++] = lane * bricks_per_lane + findLSB(bits);
        bits &= bits - 1u;
    }
    barrier();
}

bool reaches_tile(BlockLamp lamp, ivec3 cell_offset) {
    float reach = lamp_reach(lamp.level);
    while (lamp.parts != 0u) {
        LampGeometry shape = take_lamp_part(lamp);
        vec3 gap = max(abs(vec3(cell_offset) + shape.center - 4.0) - 4.0, vec3(0.0));
        if (dot(gap, gap) < reach * reach) return true;
    }
    return false;
}

// Sparse tiles index each emitter for the visibility masks. On overflow,
// retain the complete 4^3 brick neighbourhood around this 8^3 receiver.
// The one-brick apron covers the support of nearLampWeight.
void detailList(ivec3 base, int tile) {
    uint light_count = 0u;
    uvec2 nearby = uvec2(0);
    for (int brick_index = 0; brick_index < int(count); brick_index++) {
        ivec3 brick = sourceBrick(base, int(occupied[brick_index]));
        ivec3 brick_offset = (brick - base + 4) / 4;
        if (all(lessThan(uvec3(brick_offset), uvec3(4)))) {
            int bit = brick_offset.x + 4 * brick_offset.z + 16 * brick_offset.y;
            nearby[bit >> 5] |= 1u << (bit & 31);
        }
        if (light_count > DETAIL_LIMIT) continue;
        uvec2 mask = worldPointMask(brick);
        while ((mask.x | mask.y) != 0u && light_count <= DETAIL_LIMIT) {
            ivec3 cell = worldTakePoint(mask, brick);
            // Count the block once if any emitting face reaches the tile.
            if (!reaches_tile(prepared_lamp(cell).source, cell - base)) continue;
            if (light_count < DETAIL_LIMIT) lights[tile + 2 + light_count] = uint(world_slot_index(cell));
            light_count++;
        }
    }
    if (light_count > DETAIL_LIMIT) {
        lights[tile + 2] = nearby.x;
        lights[tile + 3] = nearby.y;
    }
    lights[tile] = light_count;
}

// All bright emitters, including those outside the contact neighbourhood.
// The ascending order from collect lets us publish one word per occupied page.
void extendedList(ivec3 base, int tile) {
    uint pages = 0u;
    int page = -1;
    uint bits = 0u;
    for (int index = 0; index < int(count); ++index) {
        int address = int(occupied[index]);
        ivec3 brick = sourceBrick(base, address);
        vec3 gap = max(abs(vec3(brick - base) - 2.0) - 6.0, vec3(0.0));
        if (dot(gap, gap) >= LAMP_RADIUS * LAMP_RADIUS) continue;
        uvec2 extended = extended_sources[brickIndex(brick)];
        if ((extended.x | extended.y) == 0u) continue;
        if (page != (address >> 5)) {
            if (page >= 0) lights[tile + 1 + page] = bits;
            page = address >> 5;
            pages |= 1u << page;
            bits = 0u;
        }
        bits |= 1u << (address & 31);
    }
    if (page >= 0) lights[tile + 1 + page] = bits;
    lights[tile] = pages;
}

uvec2 directAt(ivec3 cell, ivec3 base, out IrradianceCube surface_field, out bool water_dependent) {
    water_dependent = false;
    surface_field = IrradianceCube(mat3(0.0), mat3(0.0));
    if (count == 0u) return uvec2(0);
    uint receiver_kind = kind_at(cell);
    if (receiver_kind == KV_UNKNOWN || receiver_kind == KV_SOLID) return uvec2(0);
    vec3 receiver_position = vec3(cell) + 0.5;
    vec3 total = vec3(0.0), first_moment = vec3(0.0);
    vec3 cell_emission = vec3(0.0);
    for (int brick_index = 0; brick_index < int(count); brick_index++) {
        ivec3 brick = sourceBrick(base, int(occupied[brick_index]));
        vec3 near = max(abs(vec3(brick) + 2.0 - receiver_position) - 2.0, vec3(0.0));
        if (dot(near, near) >= LAMP_RADIUS * LAMP_RADIUS) continue;
        uvec2 mask = worldPointMask(brick);
        while ((mask.x | mask.y) != 0u) {
            ivec3 target = worldTakePoint(mask, brick);
            PreparedLamp record = prepared_lamp(target);
            BlockLamp lamp = record.source;
            // The cached and per-pixel fractions use the same probe lattice.
            // Every part shares this partition, even on opposite walls.
            vec3 offset = vec3(target - cell);
            float cached_share = 1.0 - detail_fraction(record.support, vec4(dot(offset, offset))).x;
            cached_share *= 1.0 - record.extended;
            while (lamp.parts != 0u) {
                LampGeometry shape = take_lamp_part(lamp);
                vec3 delta = vec3(target) + shape.center - receiver_position;
                float distance_squared = dot(delta, delta);
                float strength = lampIntensity(lamp.level, distance_squared, shape.radius);
                if (strength <= 0.0) continue;
                vec3 incoming = lamp.tint * strength;
                if (target == cell) {
                    cell_emission += incoming;
                    continue;
                }
                vec3 light_direction = delta * inversesqrt(max(1e-6, distance_squared));
                bool through_water;
                incoming *= lampSegment(receiver_position, delta, target, through_water);
                water_dependent = water_dependent || through_water;
                total += incoming;
                first_moment += light_direction * luminance(incoming);
                add_direction(surface_field, incoming * cached_share, light_direction);
            }
        }
    }
    uvec2 incident = packDirect(vec3(0.0), 0.25 * total, 0.25 * first_moment);
    incident.x |= packEnergy(0.25 * cell_emission);
    return incident;
}

// The cache wraps in world coordinates. Scrolling changes the available
// source halo only at the entering and leaving sides of the window.
bool halo_changed(ivec3 base) {
    ivec3 old_base = base + cellOrigin() - cell_origin_at(previousCameraPositionInt);
    const ivec3 margin = ivec3(4 * lamp_halo);
    return min(base, margin) != min(old_base, margin)
           || min(extent - base - 8, margin) != min(extent - old_base - 8, margin);
}

void main() {
    ivec3 base = 8 * ivec3(gl_WorkGroupID.xzy);
    int tile = receiverTile(base);
    uint lane = gl_LocalInvocationIndex;
    uint local_column = lane % column_count;
    uint column = uint(tile) * column_count + local_column;
    int first_y = int(gl_LocalInvocationID.z) * slice_height;
    if (lane < column_count) water_paths[lane] = 0u;
    if (lane == 0u) dirty = frameCounter <= 1 || halo_changed(base) ? brick_light_changed : 0u;
    barrier();
    uint changes = 0u;
    for (int brick_index = int(lane); brick_index < candidate_bricks; brick_index += int(tile_lanes)) {
        ivec3 brick_position = sourceBrick(base, brick_index);
        if (worldContains(brick_position)) changes |= brick_flags[brickIndex(brick_position)];
    }
    // Biome blending changes absorption continuously without moving the
    // lamp or the blockers. The last geometry update identified exactly
    // which receivers need their sums evaluated again.
    bool absorption_changed = waterAttenuation(viewerClimate()) != waterAttenuation(previous_lamp_climate);
    uint slice_mask = ((1u << slice_height) - 1u) << first_y;
    uint wet = absorption_changed ? wet_columns[column] & slice_mask : 0u;
    changes &= brick_light_changed | brick_edited;
    if (wet != 0u) changes |= update_water_paths;
    if (changes != 0u) atomicOr(dirty, changes);
    barrier();
    bool rebuild = (dirty & brick_light_changed) != 0u;
    if (!rebuild && (dirty & update_water_paths) == 0u) {
        if (lane == 0u) lampDirty[tile] = dirty;
        return;
    }
    collect(base, lane);
    if (rebuild && lane == 0u) {
        detailList(base, TILE_WORDS * tile);
        extendedList(base, TILE_WORDS * tile + extended_list);
    }
    bool changed = false;
    uint next_wet = 0u;
    for (int cell_y = first_y; cell_y < first_y + slice_height; cell_y++) {
        if (!rebuild && (wet & (1u << cell_y)) == 0u) continue;
        ivec3 cell = base + ivec3(gl_LocalInvocationID.x, cell_y, gl_LocalInvocationID.y);
        int slot = world_slot_index(cell);
        IrradianceCube surface_field;
        bool water_dependent;
        uvec2 direct = directAt(cell, base, surface_field, water_dependent);
        if (water_dependent) next_wet |= 1u << cell_y;
        changed = changed || direct != lampData[slot];
        lampData[slot] = direct;

        // Only the full incident field feeds the indirect solver. Updating
        // the surface partition alone need not invalidate that solver.
        for (int axis = 0; axis < 3; ++axis) {
            vec3 positive = surface_field.positive[axis];
            vec3 negative = surface_field.negative[axis];
            lampData[surface_lamp_index(slot) + axis] =
                uvec2(pack_lamp_lobe(positive), pack_lamp_lobe(negative));
        }
    }
    if (rebuild && next_wet != 0u) atomicOr(water_paths[local_column], next_wet);
    if (changed) atomicOr(dirty, lamp_field_changed);
    barrier();
    if (rebuild && lane < column_count) wet_columns[column] = water_paths[lane];
    if (lane == 0u) lampDirty[tile] = dirty & ~update_water_paths;
}
