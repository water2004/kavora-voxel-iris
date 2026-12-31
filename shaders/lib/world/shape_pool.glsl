#ifndef KV_SHAPE_POOL
#define KV_SHAPE_POOL
#include "/lib/world/directory.glsl"

// Corner links exist only during capture and assembly. After prepare,
// projection reads compact ranges of faces and never chases vertex links.
const uint cell_slots = uint(voxel_count);
// Shadow vertices publish a list head here. Prepare replaces it with a
// geometry record before any visibility query reads the same address.
const uint cell_geometry_base = regional_brick_base + words_per_regional_brick * regional_brick_count;
const uint previous_shape_base = cell_geometry_base + cell_slots;
const uint corner_base = previous_shape_base + cell_slots;
const uint corner_words = 4u;
const uint corner_capacity = 2u * cell_slots;
const uint panel_base = corner_base + corner_words * corner_capacity;
// Four unique corners per face. Duplicated invocations only over-reserve.
const uint mask_base = panel_base + corner_capacity / 4u;
const uint incomplete_model = 0xffffffffu;
const uint solid_layer = 0u, cutout_layer = 1u, translucent_layer = 2u;

// Zero terminates a cell's list. All other links are one-based.
uint corner_address(uint link) {
    return corner_base + corner_words * (link - 1u);
}

// Each corner occupies four words: layer and vertex ID, next link,
// position in 1/64 blocks (both endpoints fit in seven bits), and cutout UV.
const uint corner_link_word = 1u;
const uint corner_position_word = 2u;
const uint corner_uv_word = 3u;
const uint corner_layer_shift = 30u;
const uvec3 corner_shifts = uvec3(0, 7, 14);

uint next_corner(uint link) {
    return directory[corner_address(link) + corner_link_word];
}

uint corner_layer(uint address) {
    return directory[address] >> corner_layer_shift;
}

vec2 corner_uv(uint address) {
    return unpackUnorm2x16(directory[address + corner_uv_word]);
}

uint encode_corner_position(ivec3 position) {
    uvec3 fields = uvec3(position) << corner_shifts;
    return fields.x | fields.y | fields.z;
}

ivec3 corner_position(uint address) {
    return ivec3((uvec3(directory[address + corner_position_word]) >> corner_shifts) & 127u);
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

uint cell_geometry_address(ivec3 cell) {
    return cell_geometry_base + uint(flatten(cell.xzy, voxel_extent.xz));
}

uint geometry_at(ivec3 cell) {
    return in_voxel_window(cell) ? directory[cell_geometry_address(cell)] : 0u;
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
