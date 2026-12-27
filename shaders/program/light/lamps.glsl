layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;
const ivec3 workGroups = ivec3(16, 16, 8);

#include "/lib/world/scene.glsl"
#include "/lib/light/field.glsl"
#include "/lib/light/prepared_lamp.glsl"

// Each workgroup owns one 8³ receiver tile. Its Z lanes split the height
// of each XZ column, sharing the same sorted source list.
const uint column_count = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
const uint tile_lanes = column_count * gl_WorkGroupSize.z;
const int slice_height = receiver_tile_edge / int(gl_WorkGroupSize.z);
const float tile_half_extent = 0.5 * float(receiver_tile_edge);
const float brick_half_extent = 0.5 * float(brick_edge);
const int bricks_per_lane = (candidate_bricks + int(tile_lanes) - 1) / int(tile_lanes);
shared uint lane_offsets[tile_lanes];
shared uint visible_water_rows[column_count];
shared uint source_bricks[candidate_bricks];
shared uint source_brick_count;
shared uint tile_flags;
const uint refresh_water_paths = 8u;

void collect_source_bricks(ivec3 tile_origin, uint lane) {
    uint brick_bits = 0u;
    for (int lane_offset = 0; lane_offset < bricks_per_lane; lane_offset++) {
        int brick_index = int(lane) * bricks_per_lane + lane_offset;
        if (brick_index >= candidate_bricks) break;
        ivec3 brick_position = source_brick_origin(tile_origin, brick_index);
        uvec2 source_mask = brick_lamp_mask(brick_position);
        if ((source_mask.x | source_mask.y) != 0u) brick_bits |= 1u << lane_offset;
    }
    lane_offsets[lane] = bitCount(brick_bits);
    barrier();
    // Deterministic scan. The per-pixel visibility byte and its source
    // order must agree on every replay, including after a window scroll.
    if (lane == 0u) {
        uint sum = 0u;
        for (uint producer = 0u; producer < tile_lanes; ++producer) {
            uint lane_count = lane_offsets[producer];
            lane_offsets[producer] = sum;
            sum += lane_count;
        }
        source_brick_count = sum;
    }
    barrier();
    uint write_index = lane_offsets[lane];
    while (brick_bits != 0u) {
        source_bricks[write_index++] = lane * bricks_per_lane + findLSB(brick_bits);
        brick_bits &= brick_bits - 1u;
    }
    barrier();
}

bool reaches_tile(BlockLamp lamp, ivec3 cell_offset) {
    float reach = lamp_reach(lamp.normalized_level);
    while (lamp.parts != 0u) {
        LampGeometry shape = take_lamp_part(lamp);
        vec3 from_center = vec3(cell_offset) + shape.center - tile_half_extent;
        vec3 gap = max(abs(from_center) - tile_half_extent, vec3(0.0));
        if (dot(gap, gap) < reach * reach) return true;
    }
    return false;
}

// Sparse tiles index each emitter for the visibility masks. On overflow,
// retain the complete 4^3 brick neighbourhood around this 8^3 receiver.
// The one-brick apron covers the support of near_lamp_weight.
void write_near_sources(ivec3 tile_origin, int tile) {
    uint source_count = 0u;
    uvec2 nearby_bricks = uvec2(0);
    for (int brick_index = 0; brick_index < int(source_brick_count); brick_index++) {
        ivec3 brick = source_brick_origin(tile_origin, int(source_bricks[brick_index]));
        ivec3 brick_offset = (brick - near_list_origin(tile_origin)) / brick_edge;
        if (all(lessThan(uvec3(brick_offset), uvec3(near_bricks_per_axis)))) {
            int bit = brick_bit_index(brick_offset);
            nearby_bricks[bit >> 5] |= 1u << (bit & 31);
        }
        if (source_count > sparse_lamp_capacity) continue;
        uvec2 source_mask = brick_lamp_mask(brick);
        while ((source_mask.x | source_mask.y) != 0u && source_count <= sparse_lamp_capacity) {
            ivec3 cell = take_lamp_cell(source_mask, brick);
            // Count the block once if any emitting face reaches the tile.
            if (!reaches_tile(prepared_lamp(cell).source, cell - tile_origin)) continue;
            if (source_count < sparse_lamp_capacity)
                lamp_tiles[tile].near_sources[source_count] = uint(world_slot_index(cell));
            source_count++;
        }
    }
    if (source_count > sparse_lamp_capacity) {
        lamp_tiles[tile].near_sources[0] = nearby_bricks.x;
        lamp_tiles[tile].near_sources[1] = nearby_bricks.y;
    }
    lamp_tiles[tile].source_count = source_count;
}

// All bright emitters, including those outside the contact neighbourhood.
// Sorted brick indices let us publish a page once, after its final bit.
void write_projected_sources(ivec3 tile_origin, int tile) {
    // Compare the two boxes at their closest points, including sources
    // on the far edge of a brick and receivers on the near edge of a tile.
    const float half_extent_sum = tile_half_extent + brick_half_extent;
    const float center_offset = tile_half_extent - brick_half_extent;
    uint pages = 0u;
    int page = -1;
    uint brick_bits = 0u;
    for (int index = 0; index < int(source_brick_count); ++index) {
        int brick_index = int(source_bricks[index]);
        ivec3 brick = source_brick_origin(tile_origin, brick_index);
        vec3 center_delta = vec3(brick - tile_origin) - center_offset;
        vec3 gap = max(abs(center_delta) - half_extent_sum, vec3(0.0));
        if (dot(gap, gap) >= LAMP_RADIUS * LAMP_RADIUS) continue;
        uvec2 extended = extended_sources[local_brick_index(brick)];
        if ((extended.x | extended.y) == 0u) continue;
        if (page != (brick_index >> 5)) {
            if (page >= 0) lamp_tiles[tile].projected_bricks[page] = brick_bits;
            page = brick_index >> 5;
            pages |= 1u << page;
            brick_bits = 0u;
        }
        brick_bits |= 1u << (brick_index & 31);
    }
    if (page >= 0) lamp_tiles[tile].projected_bricks[page] = brick_bits;
    lamp_tiles[tile].projected_pages = pages;
}

uvec2 integrate_lamps(ivec3 cell, ivec3 tile_origin, out IrradianceCube surface_irradiance, out bool water_dependent) {
    water_dependent = false;
    surface_irradiance = IrradianceCube(mat3(0.0), mat3(0.0));
    if (source_brick_count == 0u) return uvec2(0);
    uint receiver_kind = kind_at(cell);
    if (receiver_kind == KV_UNKNOWN || receiver_kind == KV_SOLID) return uvec2(0);
    vec3 receiver_position = vec3(cell) + 0.5;
    vec3 incident_sum = vec3(0.0), first_moment = vec3(0.0);
    vec3 cell_emission = vec3(0.0);
    for (int brick_index = 0; brick_index < int(source_brick_count); brick_index++) {
        ivec3 brick = source_brick_origin(tile_origin, int(source_bricks[brick_index]));
        vec3 brick_gap = max(abs(vec3(brick) + 2.0 - receiver_position) - 2.0, vec3(0.0));
        if (dot(brick_gap, brick_gap) >= LAMP_RADIUS * LAMP_RADIUS) continue;
        uvec2 source_mask = brick_lamp_mask(brick);
        while ((source_mask.x | source_mask.y) != 0u) {
            ivec3 source_cell = take_lamp_cell(source_mask, brick);
            PreparedLamp prepared = prepared_lamp(source_cell);
            BlockLamp lamp = prepared.source;
            // The cached and per-pixel fractions use the same probe lattice.
            // Every part shares this partition, even on opposite walls.
            vec3 offset = vec3(source_cell - cell);
            float cached_share = 1.0 - detail_fraction(prepared.support, vec4(dot(offset, offset))).x;
            cached_share *= 1.0 - prepared.extended;
            while (lamp.parts != 0u) {
                LampGeometry shape = take_lamp_part(lamp);
                vec3 delta = vec3(source_cell) + shape.center - receiver_position;
                float distance_squared = dot(delta, delta);
                float strength = lamp_intensity(lamp.normalized_level, distance_squared, shape.radius);
                if (strength <= 0.0) continue;
                vec3 incoming = lamp.tint * strength;
                if (source_cell == cell) {
                    cell_emission += incoming;
                    continue;
                }
                vec3 light_direction = delta * inversesqrt(max(1e-6, distance_squared));
                bool through_water;
                incoming *= lamp_segment_transmission(receiver_position, delta, source_cell, through_water);
                water_dependent = water_dependent || through_water;
                incident_sum += incoming;
                first_moment += light_direction * luminance(incoming);
                add_direction(surface_irradiance, incoming * cached_share, light_direction);
            }
        }
    }
    uint emission = pack_radiance(0.25 * cell_emission);
    return pack_incident_light(emission, 0.25 * incident_sum, 0.25 * first_moment);
}

// The cache wraps in world coordinates. Scrolling changes the available
// source halo only at the entering and leaving sides of the window.
bool halo_changed(ivec3 tile_origin) {
    ivec3 previous_origin = tile_origin + voxel_origin() - cell_origin_at(previousCameraPositionInt);
    ivec3 last_origin = voxel_extent - receiver_tile_edge;
    const ivec3 margin = ivec3(brick_edge * lamp_halo);
    return min(tile_origin, margin) != min(previous_origin, margin)
           || min(last_origin - tile_origin, margin) != min(last_origin - previous_origin, margin);
}

void main() {
    ivec3 tile_origin = receiver_tile_edge * ivec3(gl_WorkGroupID.xzy);
    int tile = receiver_tile_index(tile_origin);
    uint lane = gl_LocalInvocationIndex;
    uint local_column = lane % column_count;
    uint column_index = uint(tile) * column_count + local_column;
    int slice_start = int(gl_LocalInvocationID.z) * slice_height;
    if (lane < column_count) visible_water_rows[lane] = 0u;
    if (lane == 0u) tile_flags = frameCounter <= 1 || halo_changed(tile_origin) ? brick_light_changed : 0u;
    barrier();

    uint changes = 0u;
    for (int brick_index = int(lane); brick_index < candidate_bricks; brick_index += int(tile_lanes)) {
        ivec3 brick_position = source_brick_origin(tile_origin, brick_index);
        if (in_voxel_window(brick_position)) changes |= brick_flags[local_brick_index(brick_position)];
    }
    // Biome blending changes absorption continuously without moving the
    // lamp or the blockers. The last geometry update identified exactly
    // which receivers need their sums evaluated again.
    bool absorption_changed = waterAttenuation(viewerClimate()) != waterAttenuation(previous_lamp_climate);
    uint slice_mask = ((1u << slice_height) - 1u) << slice_start;
    uint rows_to_refresh = absorption_changed ? wet_columns[column_index] & slice_mask : 0u;
    changes &= brick_light_changed | brick_edited;
    if (rows_to_refresh != 0u) changes |= refresh_water_paths;
    if (changes != 0u) atomicOr(tile_flags, changes);
    barrier();

    bool rebuild_tile = (tile_flags & brick_light_changed) != 0u;
    if (!rebuild_tile && (tile_flags & refresh_water_paths) == 0u) {
        if (lane == 0u) tile_changes[tile] = tile_flags;
        return;
    }
    // A change in absorption alone reuses both lists and the wet mask.
    // All lanes must still enter the same barriers to collect the sources.
    collect_source_bricks(tile_origin, lane);
    if (rebuild_tile && lane == 0u) {
        write_near_sources(tile_origin, tile);
        write_projected_sources(tile_origin, tile);
    }

    bool incident_changed = false;
    uint wet_rows = 0u;
    for (int cell_y = slice_start; cell_y < slice_start + slice_height; cell_y++) {
        if (!rebuild_tile && (rows_to_refresh & (1u << cell_y)) == 0u) continue;
        ivec3 cell = tile_origin + ivec3(gl_LocalInvocationID.x, cell_y, gl_LocalInvocationID.y);
        int slot = world_slot_index(cell);
        IrradianceCube surface_irradiance;
        bool water_dependent;
        uvec2 incident = integrate_lamps(cell, tile_origin, surface_irradiance, water_dependent);
        if (water_dependent) wet_rows |= 1u << cell_y;
        incident_changed = incident_changed || incident != lamp_data[slot];
        lamp_data[slot] = incident;

        // Only the full incident field feeds the indirect solver. Updating
        // the surface partition alone need not invalidate that solver.
        for (int axis = 0; axis < 3; ++axis) {
            vec3 positive = surface_irradiance.positive[axis];
            vec3 negative = surface_irradiance.negative[axis];
            lamp_data[surface_lamp_index(slot) + axis] =
                uvec2(pack_lamp_lobe(positive), pack_lamp_lobe(negative));
        }
    }
    if (rebuild_tile && wet_rows != 0u) atomicOr(visible_water_rows[local_column], wet_rows);
    if (incident_changed) atomicOr(tile_flags, lamp_field_changed);
    barrier();
    if (rebuild_tile && lane < column_count) wet_columns[column_index] = visible_water_rows[lane];
    if (lane == 0u) tile_changes[tile] = tile_flags & ~refresh_water_paths;
}
