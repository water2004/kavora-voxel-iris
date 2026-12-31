#include "/lib/cloud/state.glsl"
#include "/lib/cloud/filter.glsl"
#include "/lib/core/storage.glsl"

// Texture axes are X, Z, height. The four cascades stack vertically.
// Distances below use material cells, before the nonlinear altitude stretch.
const int cloud_layers_per_level = 128;
const int cloud_optical_stride = 2;
const int cloud_brick_edge = 4;
// R8 clearance in whole bricks, truncated by both distance filters.
const int max_clearance_bricks = 10;
const int cloud_brick_width = cloud_window_width / cloud_brick_edge;
const int cloud_brick_layers = cloud_layers_per_level / cloud_brick_edge;
// One invocation develops a vertical run of material cells.
const int cloud_slices_per_task = 8;
const int cloud_tasks_per_column = cloud_layers_per_level / cloud_slices_per_task;

const vec3 cloud_atlas_size =
    vec3(cloud_window_width, cloud_window_width, cloud_layers_per_level * cloud_level_count);

// RG8 stores the square root of scaled sun and sky optical depth.
const vec2 cloud_depth_scale = vec2(48.0, 192.0);
// Convert the eroded liquid estimate to optical depth. Ice columns
// already store true optical depth, so they do not use this factor.
const float LIQUID_BEAM_EXTINCTION = 1.54;

const float CLOUD_RANGE = 24000.0;
float cloud_extinction() {
    return 0.178 * cloud_density_scale();
}

// Reserve the first 48 m for high frequency self-shadowing. The
// optical grid stores the remaining sun integral at the shading point.
const float CLOUD_NEAR_SUN = 48.0;

const vec4 CLOUD_JOIN = vec4(1190.0, 3230.0, 8640.0, 21000.0);
const vec4 CLOUD_END = vec4(1650.0, 4260.0, 11520.0, CLOUD_RANGE);

float cloud_altitude(float cell) {
    return CLOUD_BASE + cell * (12.0 + 0.09375 * cell);
}

float cloud_height_cell(float height) {
    float height_above_base = max(0.0, height - CLOUD_BASE);
    return 2.0 * height_above_base / (12.0 + sqrt(144.0 + 0.375 * height_above_base));
}

int cloud_cascade(float horizontal_distance) {
    return horizontal_distance < CLOUD_END.x   ? 0
           : horizontal_distance < CLOUD_END.y ? 1
           : horizontal_distance < CLOUD_END.z ? 2
                                               : 3;
}

// Column generation needs the unwrapped position for weather and noise.
// Only physical addresses wrap, including for negative world coordinates.
ivec2 cloud_column(int level, ivec2 local) {
    return cloud_windows[level].xy + local - cloud_window_width / 2;
}

ivec2 wrapped_cloud_column(ivec2 column) {
    return column & (cloud_window_width - 1);
}

int climate_column_index(int level, ivec2 column) {
    return flatten(ivec3(wrapped_cloud_column(column), level), ivec2(cloud_window_width));
}

ivec3 cloud_material_texel(int level, ivec2 column, int layer) {
    return ivec3(wrapped_cloud_column(column), level * cloud_layers_per_level + layer);
}

ivec3 cloud_brick_texel(int level, ivec2 brick_xz, int layer) {
    return ivec3(brick_xz & (cloud_brick_width - 1), level * cloud_brick_layers + layer);
}

int cloud_brick_index(ivec3 texel) {
    return flatten(texel, ivec2(cloud_brick_width));
}

// Horizontal positions are eye-relative in blocks. Add only the low bits
// of the snapped origin to retain subcell precision at the world border.
vec2 cloud_grid_xz(int level, vec2 horizontal_position) {
    vec4 grid = cloud_grid_offsets[level];
    return (horizontal_position + grid.xy) * grid.w + vec2(wrapped_cloud_column(cloud_windows[level].xy));
}

// Normalized coordinates match across the two textures, but the last
// filterable center is half a material cell or one full cell from the edge.
vec3 cloud_sample_uvw(int level, vec2 horizontal_position, float height_cell, float texel_stride) {
    float inset = 0.5 * texel_stride;
    float layer = clamp(height_cell, inset, float(cloud_layers_per_level) - inset);
    return vec3(cloud_grid_xz(level, horizontal_position), layer + float(level * cloud_layers_per_level))
           / cloud_atlas_size;
}

bool cloud_refresh_due(int level) {
    return refresh_cloud_material != 0 || ((frameCounter - level) & cloud_refresh_mask) == 0;
}

bool cloud_window_moved(int level) {
    return any(notEqual(cloud_windows[level].zw, ivec2(0)));
}

bool is_new_cloud_column(ivec2 local, int level) {
    // local is the unsigned cell index in the NEW window. A previous
    // local coordinate outside the old window identifies the exposed L.
    return any(greaterThanEqual(uvec2(local + cloud_windows[level].zw), uvec2(cloud_window_width)));
}

ivec2 cloud_column_center(ivec2 cell, int level) {
    int stride = int(cloud_grid_offsets[level].z);
    return cell * stride + (stride >> 1);
}

// Fraction of a coarse cell expected to survive detail erosion. Both the
// distant horizon and the ground shadow integrate unresolved cloud edges.
float surviving_cloud_fraction(vec4 material) {
    float profile = max(0.001, material.r);
    float kind = saturate(material.b / profile);
    float half_coverage = 0.108 + 0.118 * kind;
    return exp2(-pow(half_coverage / profile, 2.25 + 4.0 * kind * kind));
}

// outerOut and the packed convection buffer describe the same 512 x 512 x 16
// footprint. The horizon pass preserves each column's XZ address.
const int outer_level = cloud_level_count - 1;
const int outer_width = 2 * cloud_window_width;
const int outer_layers = 16;
const float outer_height_stride = float(cloud_layers_per_level / outer_layers);
const vec3 outer_atlas_size = vec3(outer_width, outer_width, outer_layers);

ivec2 outer_center() {
    return cloud_windows[outer_level].xy >> 1;
}

ivec2 wrapped_outer_column(ivec2 column) {
    return column & (outer_width - 1);
}

int convection_index(ivec3 texel) {
    return flatten(texel, ivec2(outer_width));
}

// Distant liquid uses the last snap origin. One column is twice as
// wide as in the fourth ring. An eight-cell shift remains exact.
ivec2 outer_column(ivec2 local) {
    return outer_center() + local - outer_width / 2;
}

ivec2 outer_column_center(ivec2 cell) {
    return (cell * 2 + 1) * int(cloud_grid_offsets[outer_level].z);
}

bool is_new_outer_column(ivec2 local) {
    ivec2 shift = cloud_windows[outer_level].zw;
    // A saturated window shift may denote a much larger teleport.
    return any(greaterThanEqual(abs(shift), ivec2(cloud_window_width)))
           || any(greaterThanEqual(uvec2(local + (shift >> 1)), uvec2(outer_width)));
}
