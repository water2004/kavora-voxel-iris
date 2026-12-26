#ifndef KV_SHAPE_POOL
#define KV_SHAPE_POOL
#include "/lib/world/directory.glsl"

// Shadow capture links face rectangles by cell. Prepare consumes each list
// and reuses its head for the geometry record read by all subsequent rays.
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
// A model keeps its original face list alongside the occupancy mask.
// Point queries walk the mask. Area queries can project its opaque faces.
const uint mask_stride = mask_words + 1u;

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
