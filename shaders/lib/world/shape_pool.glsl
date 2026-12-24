#ifndef KV_SHAPE_POOL
#define KV_SHAPE_POOL
#include "/lib/world/directory.glsl"

// Shadow capture links face rectangles by cell. Prepare consumes each list
// and reuses its head for the blocker read by all rays for the rest of the frame.
const uint cell_slots = uint(cellCount);
const uint shape_heads = regionalBase + 3u * cell_slots;
const uint previous_shape = shape_heads + cell_slots;
const uint face_base = previous_shape + cell_slots;
const uint mask_base = face_base + 2u * cell_slots;
const uint face_words = 4u;
const uint max_faces = (mask_base - face_base) / face_words;
// Heads pack a one-based face link, a cutout flag, six outer sides and an unsupported flag.
const uint face_index_mask = 0x00ffffffu;
const uint cutout_shape = 0x01000000u;
const uint unsupported_shape = 0x80000000u;
const uint mask_words = 16u * 16u * 16u / 32u;

// The lower 28 bits store the box axes, a one-based mask handle, or the
// original tint and material used by transmission(). Empty cells store zero.
const uint shadow_solid = 1u;
const uint shadow_water = 2u;
const uint shadow_filter = 3u;
const uint shadow_box = 4u;
const uint shadow_mask = 5u;
const uint shadow_shift = 28u;
const uint shadow_payload = 0x0fffffffu;

uint encode_blocker(uvec2 voxel, uint kind, uint handle) {
    if (kind == KV_SOLID) return shadow_solid << shadow_shift;
    if (kind == KV_PARTIAL) {
        if (handle != 0u) return (shadow_mask << shadow_shift) | handle;
        return (shadow_box << shadow_shift) | (voxel.y & shadow_payload);
    }
    if (kind == KV_WATER) return shadow_water << shadow_shift;
    if (kind == KV_GLASS || kind == KV_LEAVES)
        return (shadow_filter << shadow_shift) | (voxel.x & shadow_payload);
    return 0u;
}

uint shadow_handle(uint record) {
    return detailed_block_shadows && (record >> shadow_shift) == shadow_mask ? record & shadow_payload : 0u;
}

uint shape_cell(ivec3 cell) {
    return shape_heads + uint(flatten(cell.xzy, extent.xz));
}

uint blocker_at(ivec3 cell) {
    return worldContains(cell) ? directory[shape_cell(cell)] : 0u;
}

uint mask_offset(uint handle) {
    return mask_base + (handle - 1u) * mask_words;
}
#endif
