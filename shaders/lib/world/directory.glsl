#ifndef KV_WORLD_DIRECTORY
#define KV_WORLD_DIRECTORY
#include "/lib/core/bindings.glsl"
#include "/lib/core/cell.glsl"
#include "/lib/core/storage.glsl"

// Shadow capture, visible terrain and lighting share this directory.
// Local brick bits identify cells. Regional section bits identify bricks.
// Repeated vertices may set the same bit without adding duplicate lamps.
const uint brick_edited = 1u;
const uint brick_light_changed = 4u;
// A brick occupies one 64-bit mask. Its bit addressing below is X, Z, Y.
const int brick_shift = 2;
const int brick_edge = 1 << brick_shift;
const int cells_per_brick = brick_edge * brick_edge * brick_edge;
const int local_brick_count = voxel_count / cells_per_brick;
// A section uses a second 4x4x4 bit mask, this time in brick units.
const int section_shift = 4;
const int section_edge = 1 << section_shift;
const int section_brick_edge = section_edge / brick_edge;
const int bricks_per_section = section_brick_edge * section_brick_edge * section_brick_edge;
const ivec3 regional_extent = ivec3(32, 16, 32);
const int regional_section_count = regional_extent.x * regional_extent.y * regional_extent.z;

// Sprite rectangles are stable for the lifetime of an atlas. Resolve
// collisions by comparing both words, including cropped model faces.
const uint emission_mask_capacity = 4096u;
layout(std430, binding = KV_BIND_BRICK_INDEX) buffer BrickIndex {
    // The two most recent terrain draws, indexed by frame parity.
    vec4 wind_basis[2];
    uvec2 local_sources[local_brick_count];
    uvec2 extended_sources[local_brick_count];
    // Reflection and diffuse rays ignore water. Window rays include it.
    // Both masks use the same x + 4*z + 16*y order.
    uvec2 optical_surfaces[local_brick_count];
    uvec2 optical_boundaries[local_brick_count];
    uint brick_flags[local_brick_count];
    // One bit per cell, in vertical order. The first solid or water surface
    // above a receiver decides whether its lighting is submerged.
    uvec2 column_surfaces[voxel_extent.x * voxel_extent.z];
    // Rain stops on canopies and glass too. Never use this height to infer submersion.
    uint weather_roofs[voxel_extent.x * voxel_extent.z];
    // Unlike the per-frame roof, this belongs to a world column. A puddle
    // can survive the last weather quad while Iris dries the ground.
    uint rain_exposure[voxel_extent.x * voxel_extent.z];
    // A mixed brick appears in both sets. Each mask is published independently.
    uvec2 vanilla_lamp_bricks[regional_section_count];
    uvec2 glow_lamp_bricks[regional_section_count];
    // Rectangle, emitted RGB + flags, mean coverage. A zero flag byte
    // means the matching aperture has not yet been measured.
    uvec4 emission_masks[emission_mask_capacity];
    uint emission_apertures[emission_mask_capacity]; // centroid and RMS widths in face UVs
    uint corner_count, shape_mask_count, panel_count;
    uint directory[];
};

bool indexed_lamp(uint packed_cell) {
    return indexed_lamp(cell_material(packed_cell), cell_light_fraction(packed_cell) > 0.0);
}

// The fixed header describes bricks. Large tables live in a runtime-sized
// tail: declaring millions of individual elements is expensive at GL link
// time even for programs that only read the change mask. Offsets count uints.
const uint lamp_slot_bits = 18u;
const uint lamp_slot_count = 1u << lamp_slot_bits;
const uint sprite_slot_count = 1u << 16u;
// Each regional lamp slot owns a second word for its accumulated model.
// A shared slot can still supply a color, never another block's geometry.
const uint lamp_model_base = lamp_slot_count;
const uint shared_model_slot = 1u << 31u;
const uint sprite_table_base = lamp_model_base + lamp_slot_count;
const uint face_table_base = sprite_table_base + 2u * sprite_slot_count;
const uint previous_cell_base = face_table_base + 6u * uint(voxel_count);
const uint regional_brick_base = previous_cell_base + 2u * uint(voxel_count);
const uint regional_brick_count = uint(regional_section_count * bricks_per_section);
const uint words_per_regional_brick = 3u; // representative and a 64-bit cell mask
// Fog reads only occupied bricks. Keep the summaries out of the table
// cleared every frame and write them once after both terrain draws.
const uint fog_source_base = regional_brick_base + words_per_regional_brick * regional_brick_count;
const uint words_per_fog_source = 2u; // flux and spatial moments

uint lamp_slot_index(uint hash) {
    return hash & (lamp_slot_count - 1u);
}

uint sprite_address(uint id) {
    return sprite_table_base + 2u * id;
}

uvec2 directory_pair(uint slot_index) {
    return uvec2(directory[slot_index], directory[slot_index + 1u]);
}

uint regional_brick_address(int brick_index) {
    return regional_brick_base + words_per_regional_brick * uint(brick_index);
}

uint fog_source_address(int brick_index) {
    return fog_source_base + words_per_fog_source * uint(brick_index);
}

int brick_bit_index(ivec3 local_offset) {
    return local_offset.x + brick_edge * local_offset.z + (brick_edge * brick_edge) * local_offset.y;
}

bool brick_contains(uvec2 mask, ivec3 cell) {
    int bit = brick_bit_index(cell & (brick_edge - 1));
    return (mask[bit >> 5] & (1u << (bit & 31))) != 0u;
}

ivec3 brick_offset_from_bit(int offset_index) {
    return ivec3(offset_index & (brick_edge - 1), offset_index >> (2 * brick_shift),
                 (offset_index >> brick_shift) & (brick_edge - 1));
}

int local_brick_index(ivec3 cell) {
    ivec3 brick = cell >> brick_shift;
    return flatten(brick.xzy, voxel_extent.xz / brick_edge);
}

int surface_column_index(ivec3 cell) {
    return cell.x + voxel_extent.x * cell.z;
}

const uint unobserved_column = 0u, dry_column = 1u, rainy_column = 2u;

int rain_exposure_index(ivec2 column) {
    ivec2 slot = (column + voxel_origin().xz) & (voxel_extent.xz - 1);
    return slot.x + voxel_extent.x * slot.y;
}

bool brick_was_edited(ivec3 cell) {
    return in_voxel_window(cell) && (brick_flags[local_brick_index(cell)] & brick_edited) != 0u;
}

int take_first_bit(inout uvec2 mask) {
    int mask_word = mask.x == 0u ? 1 : 0;
    int bit_index = 32 * mask_word + findLSB(mask[mask_word]);
    mask[mask_word] &= mask[mask_word] - 1u;
    return bit_index;
}

ivec3 take_lamp_cell(inout uvec2 mask, ivec3 cell) {
    return (cell & ~(brick_edge - 1)) + brick_offset_from_bit(take_first_bit(mask));
}

// Inclusive clipping in brick-local coordinates. Each 16-bit layer
// contains four Z rows of four consecutive X bits.
uvec2 brick_box(ivec3 lower, ivec3 upper) {
    uint columns = 0x11111111u * ((2u << upper.x) - (1u << lower.x));
    uint rows = 0x00010001u * ((0xffffu >> (4 * (3 - upper.z))) & (0xffffu << (4 * lower.z)));
    uint layers = (2u << upper.y) - (1u << lower.y);
    uvec2 pair = uvec2(layers, layers >> 2u);
    uvec2 slices = (pair & 1u) * 0xffffu | ((pair >> 1u) & 1u) * 0xffff0000u;
    return slices & (columns & rows);
}

uvec2 brick_lamp_mask(ivec3 cell) {
    return in_voxel_window(cell) ? local_sources[local_brick_index(cell)] : uvec2(0);
}

ivec3 wrapped_world_cell(ivec3 cell) {
    return (cell + voxel_origin()) & (voxel_extent - 1);
}

int world_slot_index(ivec3 cell) {
    ivec3 slot = wrapped_world_cell(cell);
    return flatten(slot.xzy, voxel_extent.xz);
}

// A persistent slot wraps in world space. Convert back to this frame's
// camera-relative voxel window before fetching a source or its geometry.
ivec3 cell_from_world_slot(int index) {
    int row = index / voxel_extent.x;
    ivec3 slot = ivec3(index % voxel_extent.x, row / voxel_extent.z, row % voxel_extent.z);
    return (slot - voxel_origin()) & (voxel_extent - 1);
}
#endif
