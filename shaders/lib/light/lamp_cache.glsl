#ifndef KV_LAMP_CACHE_STORAGE
#define KV_LAMP_CACHE_STORAGE
#include "/lib/world/directory.glsl"
// A tile can be rebuilt without changing any light at its receivers.
const uint lamp_field_changed = 16u;
const int DETAIL_LIMIT = 8;
// A bit per 4³ source brick, plus a summary of the occupied words.
// The same index covers the near list and every extended shadow caster.
const int lamp_halo = int(ceil(LAMP_RADIUS / 4.0));
const int lamp_span = 2 + 2 * lamp_halo;
const int candidate_bricks = lamp_span * lamp_span * lamp_span;
const int brick_words = (candidate_bricks + 31) / 32;
const int extended_list = DETAIL_LIMIT + 2;
const int TILE_WORDS = extended_list + 1 + brick_words;

ivec3 sourceBrick(ivec3 base, int index) {
    ivec3 offset = ivec3(index % lamp_span, index / (lamp_span * lamp_span), (index / lamp_span) % lamp_span);
    return base + 4 * (offset - lamp_halo);
}

const int receiver_tile_count = cellCount / (8 * 8 * 8);
layout(std430, binding = KV_BIND_LAMP_CACHE) buffer LampCache {
    vec4 previous_lamp_climate;
    uint lights[receiver_tile_count * TILE_WORDS];
    uint lampDirty[receiver_tile_count];
    // One eight-bit mask per XZ column, owned by its prepare invocation.
    // Set Y bits are receivers with at least one visible path through water.
    uint wet_columns[receiver_tile_count * 64];
    // Aperture silhouettes have 128 distinct sample coordinates on each axis.
    // Prefix 0 is empty and prefix 128 contains all four 32-bit point sets.
    uvec4 column_prefix[129];
    uvec4 row_prefix[129];
    uint projection_count;
    uvec2 lampData[];
};
// lampAt holds all incoming directions for secondary hits and volumes.
// Its low 24 bits in x hold the local emission for volumes only. The
// primary surface field omits the part traced at the actual receiver.
const int surface_lamp_base = cellCount;
const int bounceBase = surface_lamp_base + 3 * cellCount;
int surface_lamp_index(int world_slot) {
    return surface_lamp_base + 3 * world_slot;
}

uvec2 lampAt(ivec3 cell) {
    if (!worldContains(cell)) return uvec2(0);
    return lampData[world_slot_index(cell)];
}

int receiverTile(ivec3 cell) {
    ivec3 tile = wrapped_world_cell(cell) >> 3;
    return flatten(tile.xzy, extent.xz / 8);
}

int lightTile(vec3 receiver_position) {
    return TILE_WORDS * receiverTile(clamp(ivec3(floor(receiver_position)), ivec3(0), extent - 1));
}

ivec3 emitterCell(int tile, int source_index) {
    uint encoded = lights[tile + 2 + source_index];
    int linear_slot = int(encoded);
    ivec3 slot =
        ivec3(linear_slot % extent.x, linear_slot / (extent.x * extent.z), (linear_slot / extent.x) % extent.z);
    return (slot - cellOrigin()) & (extent - 1);
}

// Low eight bits in x identify connected receiver samples on each face.
ivec3 cornerOffset(int corner_index) {
    return ivec3(corner_index & 1, (corner_index >> 2) & 1, (corner_index >> 1) & 1);
}

bool openCorner(uint mask, ivec3 offset) {
    return (mask & (1u << (offset.x + 2 * offset.z + 4 * offset.y))) != 0u;
}

int bounceIndex(ivec3 cell) {
    ivec3 bounce_cell = wrapped_world_cell(cell) >> 1;
    return bounceBase + flatten(bounce_cell.xzy, extent.xz / 2);
}

// The sparse list and dense brick mask describe the same world lights.
// Walk the latter lazily so a dense group never truncates the source set.
struct LampCursor {
    int index;
    uvec2 bricks;
    ivec3 brick;
    uvec2 points;
};

LampCursor beginLamps(int tile, int count) {
    uvec2 bricks = count > DETAIL_LIMIT ? uvec2(lights[tile + 2], lights[tile + 3]) : uvec2(0);
    return LampCursor(0, bricks, ivec3(0), uvec2(0));
}

// The upper byte of each of three filtered lobes holds visibility bits.
// Lights beyond these 24 proofs still get a surface visibility query.
uint beam_bit(int ordinal) {
    return ordinal < 24 ? 1u << ordinal : 0u;
}

// Every point in a receiver cell must enumerate the same lights in
// the same order, including lights near the edge of their range.
bool nextLamp(inout LampCursor cursor, int tile, int count, ivec3 receiver, out ivec3 cell, out uint bit) {
    if (count <= DETAIL_LIMIT) {
        if (cursor.index == count) return false;
        bit = 1u << cursor.index;
        cell = emitterCell(tile, cursor.index++);
        return true;
    }
    vec3 center = vec3(receiver) + 0.5;
    bit = 0u;
    for (;;) {
        while ((cursor.points.x | cursor.points.y) == 0u) {
            if ((cursor.bricks.x | cursor.bricks.y) == 0u) return false;
            cursor.brick = (receiver & ~7) + 4 * (worldOffset4(worldTakeBit(cursor.bricks)) - 1);
            vec3 gap = max(abs(vec3(cursor.brick) + 2.0 - center) - 2.5, vec3(0.0));
            if (dot(gap, gap) >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS) continue;
            cursor.points = worldPointMask(cursor.brick);
        }
        cell = worldTakePoint(cursor.points, cursor.brick);
        // A source may sit against any wall. Bound both cells before
        // looking up the model, keeping the mask order receiver-independent.
        vec3 gap = max(vec3(abs(cell - receiver)) - 1.0, vec3(0.0));
        if (dot(gap, gap) < NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS) break;
    }
    bit = beam_bit(cursor.index++);
    return true;
}

#endif
