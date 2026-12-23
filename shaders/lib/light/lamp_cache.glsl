#ifndef KV_LAMP_CACHE_STORAGE
#define KV_LAMP_CACHE_STORAGE
#include "/lib/world/directory.glsl"
const int DETAIL_LIMIT = 8;
const int TILE_WORDS = DETAIL_LIMIT + 2;
const int receiver_tile_count = cellCount / (8 * 8 * 8);
layout(std430, binding = KV_BIND_LAMP_CACHE) buffer LampCache {
    uint lights[receiver_tile_count * TILE_WORDS];
    uint lampDirty[receiver_tile_count];
    uvec2 lampData[];
};
// Full incident field, complementary field for receivers resolving nearby
// sources themselves, then one diffuse probe per 2x2x2 group of cells.
const int distantBase = cellCount;
const int bounceBase = distantBase + cellCount;
uvec2 distantLight(int index) {
    return lampData[distantBase + index];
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

bool nextLamp(inout LampCursor cursor, int tile, int count, vec3 receiver_position, out ivec3 cell, out uint bit) {
    if (count <= DETAIL_LIMIT) {
        if (cursor.index == count) return false;
        bit = 1u << cursor.index;
        cell = emitterCell(tile, cursor.index++);
        return true;
    }
    bit = 0u;
    while ((cursor.points.x | cursor.points.y) == 0u) {
        if ((cursor.bricks.x | cursor.bricks.y) == 0u) return false;
        ivec3 base = ivec3(floor(receiver_position)) & ~7;
        cursor.brick = base + 4 * (worldOffset4(worldTakeBit(cursor.bricks)) - 1);
        vec3 distance_to_brick = max(abs(vec3(cursor.brick) + 2.0 - receiver_position) - 2.0, vec3(0.0));
        if (dot(distance_to_brick, distance_to_brick) >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS) continue;
        cursor.points = worldPointMask(cursor.brick);
    }
    cell = worldTakePoint(cursor.points, cursor.brick);
    return true;
}

#endif
