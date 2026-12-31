#ifndef KV_LAMP_CACHE_STORAGE
#define KV_LAMP_CACHE_STORAGE
#include "/lib/core/bindings.glsl"
#include "/lib/surface/emission.glsl"
#include "/lib/world/directory.glsl"
// A tile can be rebuilt without changing any light at its receivers.
const uint lamp_field_changed = 16u;
// One receiver tile moves with the voxel window. In a dense tile the
// near list adds one source brick on either side: 8 + 2 * 4 = 16 blocks.
// Those 4³ bricks fit one 64-bit mask. Offsets in lamp_cluster.glsl
// occupy exactly four bits per axis.
const int receiver_tile_edge = voxel_scroll_step;
const int near_bricks_per_axis = receiver_tile_edge / brick_edge + 2;
const int receiver_tile_count = voxel_count / (receiver_tile_edge * receiver_tile_edge * receiver_tile_edge);
const int sparse_lamp_capacity = 8;
// Dense tiles evaluate only the fraction missing from the eight probes.
// The one-brick apron also covers the outermost interpolation corner.
const float max_detail_radius = NEAR_LAMP_RADIUS - 1.0;
// A bit per 4³ source brick, plus a summary of the occupied words.
// The same index covers the near list and every extended shadow caster.
const int lamp_halo = int(ceil(LAMP_RADIUS / float(brick_edge)));
const int lamp_span = receiver_tile_edge / brick_edge + 2 * lamp_halo;
const int candidate_bricks = lamp_span * lamp_span * lamp_span;
const int brick_words = (candidate_bricks + 31) / 32;

// The same index selects a tile, its edit flags and its wet columns.
// Keep scalar alignment so std430 packs the arrays without row padding.
struct LampTile {
    uint source_count;       // capacity + 1 means dense, not an exact count
    uint crowded_neighbors;  // 3³ tiles, X first, then Z and Y
    // Sparse: one wrapped world slot per lamp. Dense: the first two words
    // form a mask of 4³ source bricks around the tile, including its apron.
    uint near_sources[sparse_lamp_capacity];
    // Each bit in projected_pages selects a nonempty word in projected_bricks.
    uint projected_pages;
    uint projected_bricks[brick_words];
};

// Minimum gap between a source brick and a projected receiver tile.
vec3 source_brick_gap(ivec3 brick_offset, float receiver_half_extent) {
    const float brick_half_extent = 0.5 * float(brick_edge);
    vec3 center_delta = vec3(brick_offset) - (receiver_half_extent - brick_half_extent);
    return max(abs(center_delta) - (receiver_half_extent + brick_half_extent), vec3(0.0));
}

ivec3 source_brick_origin(ivec3 tile_origin, int index) {
    ivec3 offset = ivec3(index % lamp_span, index / (lamp_span * lamp_span), (index / lamp_span) % lamp_span);
    return tile_origin + brick_edge * (offset - lamp_halo);
}

layout(std430, binding = KV_BIND_LAMP_CACHE) buffer LampCache {
    vec4 previous_lamp_climate;
    LampTile lamp_tiles[receiver_tile_count];
    uint tile_changes[receiver_tile_count];
    // One eight-bit mask per XZ column, shared by its vertical slices.
    // Set Y bits are receivers with at least one visible path through water.
    uint wet_columns[receiver_tile_count * receiver_tile_edge * receiver_tile_edge];
    // Aperture silhouettes have 128 distinct sample coordinates on each axis.
    // Prefix 0 is empty and prefix 128 contains all four 32-bit point sets.
    uvec4 column_prefix[129];
    uvec4 row_prefix[129];
    uint projection_count;
    uvec2 lamp_data[];
};

// Keep the large tables in a runtime-sized tail. Expanding millions of
// named entries during GL linking is expensive, even for programs that
// only read a tile flag. Offsets below count uvec2 pairs.
// The stationary field holds all directions for secondary hits and volumes.
// Its low 24 bits in x hold the local emission for volumes only. The
// primary surface field omits the part traced at the actual receiver.
const int surface_lamp_base = voxel_count;
const int bounce_base = surface_lamp_base + 3 * voxel_count;
const int prepared_lamp_base = bounce_base + voxel_count / 8;
const int pairs_per_lamp = 6;
const int item_light_base = prepared_lamp_base + pairs_per_lamp * voxel_count;

int surface_lamp_index(int world_slot) {
    return surface_lamp_base + 3 * world_slot;
}

uvec2 stationary_lamp_field(ivec3 cell) {
    if (!in_voxel_window(cell)) return uvec2(0);
    return lamp_data[world_slot_index(cell)];
}

int receiver_tile_index(ivec3 cell) {
    ivec3 tile = wrapped_world_cell(cell) / receiver_tile_edge;
    return flatten(tile.xzy, voxel_extent.xz / receiver_tile_edge);
}

// The per-pixel path may offset a surface just outside the volume.
int receiver_tile_index(vec3 receiver_position) {
    return receiver_tile_index(clamp(ivec3(floor(receiver_position)), ivec3(0), voxel_extent - 1));
}

// A pixel can lie on a tile boundary. Locate its biased receiver once,
// but keep the emitting block on its original side of the face.
struct LampReceiver {
    vec3 position;
    ivec3 cell;
    int tile;
    LampOwner owner;
};

LampReceiver locate_lamp_receiver(vec3 grid_position, vec3 normal, LampOwner owner) {
    vec3 position = grid_position + normal * lamp_receiver_bias;
    return LampReceiver(position, ivec3(floor(position)), receiver_tile_index(position), owner);
}

// Use the same XZY order for the 27-bit neighborhood here and in prepare6.
ivec3 neighbor_tile_offset(int index) {
    return ivec3(index % 3, index / 9, (index / 3) % 3) - 1;
}

ivec3 receiver_tile_origin(ivec3 cell) {
    return cell & ~(receiver_tile_edge - 1);
}

ivec3 near_list_origin(ivec3 receiver_cell) {
    return receiver_tile_origin(receiver_cell) - brick_edge;
}

// The first eight bits in a bounce record identify open corners in XZY order.
ivec3 bounce_corner_offset(int corner_index) {
    return ivec3(corner_index & 1, (corner_index >> 2) & 1, (corner_index >> 1) & 1);
}

bool corner_is_open(uint mask, ivec3 offset) {
    return (mask & (1u << (offset.x + 2 * offset.z + 4 * offset.y))) != 0u;
}

int bounce_index(ivec3 cell) {
    ivec3 bounce_cell = wrapped_world_cell(cell) >> 1;
    return bounce_base + flatten(bounce_cell.xzy, voxel_extent.xz / 2);
}

// The sparse list and dense brick mask describe the same world lights.
// Walk the latter lazily so a dense group never truncates the source set.
struct LampCursor {
    ivec3 receiver;
    vec3 probe_center;
    float probe_half_span;
    int tile;
    int source_count;
    int next_ordinal;
    uvec2 remaining_bricks;
    ivec3 brick_origin;
    uvec2 remaining_cells;
};

LampCursor begin_lamps(ivec3 receiver, int tile, int count) {
    uvec2 bricks = uvec2(0u);
    if (count > sparse_lamp_capacity)
        bricks = uvec2(lamp_tiles[tile].near_sources[0], lamp_tiles[tile].near_sources[1]);
    // Every probe that can contribute inside the whole receiving cell.
    return LampCursor(receiver, vec3(receiver), 1.0, tile, count, 0, bricks, ivec3(0), uvec2(0));
}

// When using visibility bits the builder and the pixel use identical
// bounds, so the lamp ordinal keeps its meaning across both walks.
bool next_lamp(inout LampCursor cursor, out ivec3 cell, out int ordinal) {
    ordinal = cursor.next_ordinal;
    if (cursor.source_count <= sparse_lamp_capacity) {
        if (ordinal == cursor.source_count) return false;
        uint slot = lamp_tiles[cursor.tile].near_sources[ordinal];
        ++cursor.next_ordinal;
        cell = cell_from_world_slot(int(slot));
        return true;
    }
    ivec3 receiver = cursor.receiver;
    for (;;) {
        while ((cursor.remaining_cells.x | cursor.remaining_cells.y) == 0u) {
            if ((cursor.remaining_bricks.x | cursor.remaining_bricks.y) == 0u) return false;
            ivec3 brick_offset = brick_offset_from_bit(take_first_bit(cursor.remaining_bricks));
            cursor.brick_origin = near_list_origin(receiver) + brick_edge * brick_offset;
            // The brick spans four discrete source positions along each axis.
            const float source_extent = 0.5 * float(brick_edge - 1);
            vec3 separation = abs(vec3(cursor.brick_origin) + source_extent - cursor.probe_center);
            vec3 gap = max(separation - (source_extent + cursor.probe_half_span), vec3(0.0));
            if (dot(gap, gap) >= max_detail_radius * max_detail_radius) continue;
            cursor.remaining_cells = brick_lamp_mask(cursor.brick_origin);
        }
        cell = take_lamp_cell(cursor.remaining_cells, cursor.brick_origin);
        vec3 gap = max(abs(vec3(cell) - cursor.probe_center) - cursor.probe_half_span, vec3(0.0));
        if (dot(gap, gap) < max_detail_radius * max_detail_radius) break;
    }
    ++cursor.next_ordinal;
    return true;
}

#endif
