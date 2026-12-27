#ifndef KV_SHAPE_POOL
#define KV_SHAPE_POOL
#include "/lib/world/directory.glsl"

// Corner links exist only during capture and assembly. After prepare,
// projection reads compact ranges of faces and never chases vertex links.
const uint cell_slots = uint(cellCount);
const uint shape_heads = regionalBase + 3u * cell_slots;
const uint previous_shape = shape_heads + cell_slots;
const uint face_base = previous_shape + cell_slots;
const uint corner_words = 4u;
const uint corner_capacity = 2u * cell_slots;
const uint panel_base = face_base + corner_words * corner_capacity;
// Four unique corners per face. Duplicated invocations only over-reserve.
const uint mask_base = panel_base + corner_capacity / 4u;
const uint incomplete_model = 0xffffffffu;
const uint solid_layer = 0u, cutout_layer = 1u, translucent_layer = 2u;

uint model_slot(uint link) {
    return face_base + corner_words * (link - 1u);
}
const uint mask_words = 16u * 16u * 16u / 32u;
// Point rays use occupancy. Area lights use the first panel, count and
// bounds in sixteenths of a block. A zero count denotes an alpha cutout.
const uint mask_stride = mask_words + 3u;

// Classify once after capture. All traversals use the same three-bit KV kind.
// Partial blocks carry either three 9-bit axes or a mask handle. Water, glass
// and leaves keep the original material and RGB needed for transmission.
const uint geometry_payload = 0x0fffffffu;
const uint has_shape_mask = 1u << 28u;

uint encode_geometry(uvec2 voxel, uint kind, uint handle) {
    uint record = kind << 29u;
    if (kind == KV_PARTIAL)
        return record | (handle == 0u ? (voxel.y & geometry_payload) : (has_shape_mask | handle));
    if (kind == KV_WATER || kind == KV_GLASS || kind == KV_LEAVES) return record | (voxel.x & geometry_payload);
    return record;
}

uint geometry_kind(uint record) {
    return record >> 29u;
}

uint shadow_handle(uint record) {
    return (record & has_shape_mask) != 0u ? record & geometry_payload : 0u;
}

uint shape_cell(ivec3 cell) {
    return shape_heads + uint(flatten(cell.xzy, extent.xz));
}

uint geometry_at(ivec3 cell) {
    return worldContains(cell) ? directory[shape_cell(cell)] : 0u;
}

uint kind_at(ivec3 cell) {
    return geometry_kind(geometry_at(cell));
}

// Thin sprites are visible to optical rays but do not seal a lamp beam.
bool blocks_lamp(uint kind) {
    return kind != KV_UNKNOWN && kind != KV_AIR && kind != KV_THIN;
}

uint mask_offset(uint handle) {
    return mask_base + (handle - 1u) * mask_stride;
}
#endif
