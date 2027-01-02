#ifndef KV_CELLS
#define KV_CELLS
#include "/lib/core/view.glsl"
#include "/lib/water/dye.glsl"

const uint KV_UNKNOWN = 0u, KV_AIR = 1u, KV_SOLID = 2u, KV_WATER = 3u, KV_LEAVES = 4u, KV_GLASS = 5u,
           KV_PARTIAL = 6u, KV_THIN = 7u;

// One cell per block. The window scrolls in whole tiles, which also
// defines the guaranteed overlap used by every near-field receiver.
const ivec3 voxel_extent = ivec3(128, 64, 128);
const int voxel_count = voxel_extent.x * voxel_extent.y * voxel_extent.z;
const int voxel_scroll_step = 8;

// Lamp visibility and temporal invalidation must choose the same side
// of a face. This bias is in blocks along the geometric normal.
const float lamp_receiver_bias = 0.026;

// Faces are paired as -X, +X, -Y, +Y, -Z, +Z. Flipping the low bit
// selects the adjoining face on the other side of a shared boundary.
ivec3 face_step(int face) {
    ivec3 offset = ivec3(0);
    offset[face >> 1] = (face & 1) * 2 - 1;
    return offset;
}

// World integer block coordinate of voxel cell (0, 0, 0).
ivec3 cell_origin_at(ivec3 camera_block) {
    return ((camera_block + voxel_scroll_step / 2) & ~(voxel_scroll_step - 1)) - voxel_extent / 2;
}

ivec3 voxel_origin() {
    return cell_origin_at(cameraPositionInt);
}

// Camera eye position expressed in voxel-grid coordinates.
vec3 eye_in_grid() {
    return vec3(cameraPositionInt - voxel_origin()) + cameraPositionFract;
}

// Converts a camera-relative world position into voxel-grid coordinates.
vec3 camera_to_grid(vec3 pos_relative_to_camera) {
    return pos_relative_to_camera + eye_in_grid();
}

// The grid moves by eight blocks. Blend over one scroll step inside its
// guaranteed footprint so a scroll cannot change a ray's support abruptly.
float voxel_support(vec3 eye_offset, float radius) {
    vec3 room = vec3(voxel_extent) * 0.5 - 0.5 * voxel_scroll_step - abs(eye_offset) - radius;
    return smoothstep(0.0, float(voxel_scroll_step), min(room.x, min(room.y, room.z)));
}

float voxel_support(vec3 eye_offset) {
    return voxel_support(eye_offset, 0.0);
}

// Local geometry fades relative to the eye before the eight-block
// recentering step can remove a sampled cell. Input is in cell space.
float voxel_window_weight(vec3 sample_position) {
    vec3 eye_offset = sample_position - eye_in_grid();
    return (1.0 - smoothstep(37.0, 53.0, length(eye_offset.xz)))
           * (1.0 - smoothstep(12.0, 21.0, abs(eye_offset.y)));
}

// True when integer voxel position voxel_pos lies inside [0, grid_size).
bool resident(ivec3 voxel_pos, ivec3 grid_size) {
    return all(lessThan(uvec3(voxel_pos), uvec3(grid_size)));
}

bool in_voxel_window(ivec3 cell) {
    return resident(cell, voxel_extent);
}

bool voxel_window_moved() {
    return cell_origin_at(previousCameraPositionInt) != voxel_origin();
}

// Each axis records the occupied planes at eighth-block intervals, including
// both endpoints. The remaining five bits record skylight independently.
const int model_axis_bits = 9;
const int sky_sample_shift = 3 * model_axis_bits;
const uint model_bits = (1u << sky_sample_shift) - 1u;
const uint attachment_mask = 63u;

// Facing a sheet from either side must identify the same attachment.
// Each axis has a low and high face. OR merges repeated vertices and
// preserves distinct sheets even when their combined bounds fill a cell.
uint attachment_face(vec3 offset_to_center, vec3 normal) {
    vec3 alignment = abs(normal);
    int axis = alignment.x >= max(alignment.y, alignment.z) ? 0 : alignment.y >= alignment.z ? 1 : 2;
    return 1u << (2 * axis + int(offset_to_center[axis] < 0.0));
}

// Keep both sides inside their owner even when the original model rounds
// to the cell boundary at Iris's 1/64 block coordinate precision.
float attachment_plane(int side) {
    const float inset = 1.0 / 64.0;
    return (side & 1) == 0 ? inset : 1.0 - inset;
}

// A window occupies one full column or two intersecting strips. The
// four low bits mark arms reaching -X, +X, -Z, +Z. Higher bits record
// half-widths in sixteenths. OR across vertices also works when internal
// faces between neighbors have been culled. Full cubes reach a corner.
const uint full_window = 1u << 12u;
uint window_vertex(vec2 offset_to_center) {
    vec2 radius = abs(offset_to_center);
    uint half_width = uint(round(min(radius.x, radius.y) * 0.25));
    if (half_width >= 8u) return full_window;
    uint arms = uint(offset_to_center.x >= 32.0) | (uint(offset_to_center.x <= -32.0) << 1u)
                | (uint(offset_to_center.y >= 32.0) << 2u) | (uint(offset_to_center.y <= -32.0) << 3u);
    return arms | (1u << (4u + half_width));
}

uint model_plane_bit(int axis, int plane) {
    return 1u << (axis * model_axis_bits + plane);
}

// A waterlogged model and its fluid share a cell. Only the model contributes
// geometry. Both may contribute to the five sky bits above it.
uint model_vertex(int block_class, vec3 offset_to_center, vec3 normal) {
    if (is_water_material(block_material(block_class))) return 0u;
    if (attached_faces(block_class)) return attachment_face(offset_to_center, normal);
    if (is_window_glass(block_material(block_class))) return window_vertex(offset_to_center.xz);
    ivec3 vertex = ivec3(clamp(round(4.0 - offset_to_center * 0.125), 0.0, 8.0));
    return model_plane_bit(0, vertex.x) | model_plane_bit(1, vertex.y) | model_plane_bit(2, vertex.z);
}

uvec3 unpack_model_axes(uint bounds) {
    const ivec3 shifts = ivec3(0, model_axis_bits, 2 * model_axis_bits);
    return (uvec3(bounds) >> shifts) & ((1u << model_axis_bits) - 1u);
}

uint sky_sample(float sky_light_uv) {
    int sky_level = int(clamp(round((sky_light_uv + 8.0) / 64.0), 0.0, 4.0));
    return 1u << (sky_sample_shift + sky_level);
}

float captured_sky_light(uint bounds) {
    return float(max(0, findMSB(bounds >> sky_sample_shift))) * 0.25;
}

// Packs one voxel's material, glow level, and 6-bit RGB color into a 32-bit uint for atomicMax capture:
//   bits 28..31: glow level (0..15, highest priority so lights beat non-glowing overlays)
//   bit  27:     presence flag (distinguishes occupied cell from empty air)
//   bit  26:     non-water flag (so waterlogged blocks beat water)
//   bits 18..25: block class (material and shape flag)
//   bits  0..17: 6-bit-per-channel RGB color
const uint cell_rgb_bits = 18u;

uint encode_cell(int block_class, float light_level, vec3 block_color) {
    int material_id = block_material(block_class);
    if (material_id == MAT_COLORED_WATER) block_color = water_chroma(block_color);
    uvec3 rgb6 = uvec3(round(clamp(block_color, 0.0, 1.0) * 63.0));
    return (uint(round(light_level)) << 28u) | (1u << 27u) | (uint(!is_water_material(material_id)) << 26u)
           | (uint(block_class & 255) << cell_rgb_bits) | (rgb6.r << 12u) | (rgb6.g << 6u) | rgb6.b;
}

int cell_class(uint packed_cell) {
    return int((packed_cell >> cell_rgb_bits) & 255u);
}

int cell_material(uint packed_cell) {
    return block_material(cell_class(packed_cell));
}

float cell_light_fraction(uint packed_cell) {
    return float(packed_cell >> 28u) / 15.0;
}

vec3 cell_color(uint packed_cell) {
    return vec3((uvec3(packed_cell) >> uvec3(12, 6, 0)) & 63u) / 63.0;
}

// Fraction of light transmitted through a voxel cell during GI / shadow ray marching (1 = air, 0 = opaque solid).
vec3 cell_transmission(uint packed_cell) {
    if (packed_cell == 0u) return vec3(1.0);
    int material_id = cell_material(packed_cell);
    if (material_id == MAT_LEAVES) return vec3(0.42, 0.61, 0.34);
    if (material_id == MAT_FOLIAGE) return vec3(0.84, 0.91, 0.77);
    if (material_id == MAT_TINTED_GLASS) return mix(vec3(0.1), cell_color(packed_cell), 0.82);
    if (material_id == MAT_CLEAR_GLASS || material_id == MAT_ICE) return vec3(0.94);
    if (material_id >= MAT_WARM_LIGHT || cell_light_fraction(packed_cell) > 0.0) return vec3(0.68);
    return vec3(0.0);
}
#endif
