#include "/lib/cloud/state.glsl"
#include "/lib/cloud/filter.glsl"
#include "/lib/core/storage.glsl"

// Texture axes are X, Z, height. The four cascades stack vertically.
// Distances below use material cells, before the nonlinear altitude stretch.
const int cloud_layers_per_level = 128;
const int cloud_optical_stride = 2;
const int cloud_brick_edge = 4;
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
    return 0.178 * cloudDensity();
}

// Reserve the first 48 m for high frequency self-shadowing. The
// optical grid stores the remaining sun integral at the shading point.
const float CLOUD_NEAR_SUN = 48.0;

const vec4 CLOUD_JOIN = vec4(1190.0, 3230.0, 8640.0, 21000.0);
const vec4 CLOUD_END = vec4(1650.0, 4260.0, 11520.0, CLOUD_RANGE);

float cloudHeight(float cell) {
    return CLOUD_BASE + cell * (12.0 + 0.09375 * cell);
}

float heightCell(float height) {
    float height_above_base = max(0.0, height - CLOUD_BASE);
    return 2.0 * height_above_base / (12.0 + sqrt(144.0 + 0.375 * height_above_base));
}

int cloudLevel(float horizontal_distance) {
    return horizontal_distance < CLOUD_END.x   ? 0
           : horizontal_distance < CLOUD_END.y ? 1
           : horizontal_distance < CLOUD_END.z ? 2
                                               : 3;
}

// Column generation needs the unwrapped position for weather and noise.
// Only physical addresses wrap, including for negative world coordinates.
ivec2 cloud_column(int level, ivec2 local) {
    return cloudWindow[level].xy + local - cloud_window_width / 2;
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
vec2 cloudGridXZ(int level, vec2 horizontal_position) {
    vec4 grid = cloudResidual[level];
    return (horizontal_position + grid.xy) * grid.w + vec2(wrapped_cloud_column(cloudWindow[level].xy));
}

// Normalized coordinates match across the two textures, but the last
// filterable center is half a material cell or one full cell from the edge.
vec3 cloud_sample_uvw(int level, vec2 horizontal_position, float height_cell, float texel_stride) {
    float inset = 0.5 * texel_stride;
    float layer = clamp(height_cell, inset, float(cloud_layers_per_level) - inset);
    return vec3(cloudGridXZ(level, horizontal_position), layer + float(level * cloud_layers_per_level))
           / cloud_atlas_size;
}

bool cloudRefresh(int level) {
    return cloudRelight != 0 || ((frameCounter - level) & responseMask) == 0;
}

bool cloudDirty(int level) {
    return any(notEqual(cloudWindow[level].zw, ivec2(0)));
}

bool cloudNew(ivec2 local, int level) {
    // local is the unsigned cell index in the NEW window. A previous
    // local coordinate outside the old window identifies the exposed L.
    return any(greaterThanEqual(uvec2(local + cloudWindow[level].zw), uvec2(cloud_window_width)));
}

ivec2 cloudBlock(ivec2 cell, int level) {
    int stride = int(cloudResidual[level].z);
    return cell * stride + (stride >> 1);
}

// In overcast conditions the gap between convection towers fills
// progressively with layered condensate. Keep this envelope independent
// of the individual formations and use it in every distance band.
float deckFraction() {
    float rain_deck = smoothstep(0.04, 0.86, rainStrength) * saturate(cloudCover());
    return max(rain_deck, smoothstep(1.07, 1.83, cloudCover()));
}

float layerWater(float front, float span) {
    return front * (0.39 - 0.14 * rainStrength + 0.085 * saturate(thunderStrength))
           * smoothstep(100.0, 480.0, span);
}

// Fraction of a coarse cell expected to survive detail erosion. Both the
// distant horizon and the ground shadow integrate unresolved cloud edges.
float surviving_cloud_fraction(vec4 material) {
    float profile = max(0.001, material.r);
    float kind = saturate(material.b / profile);
    float half_coverage = 0.108 + 0.118 * kind;
    return exp2(-pow(half_coverage / profile, 2.25 + 4.0 * kind * kind));
}

float convectiveGrowth(float height_cell, vec2 state, float threshold) {
    float height_factor = smoothstep(15.0, 78.0, height_cell);
    // A strong updraft cannot grow a detached crown above a dry base.
    float humidity = mix(state.x, min(state.y, state.x + 0.10), 0.19 + 0.54 * height_factor);
    return smoothstep(max(0.0, threshold - 0.17), threshold + 0.075, humidity);
}

// Distant liquid uses the last snap origin. One column is twice as
// wide as in the fourth ring. An eight-cell shift remains exact.
ivec2 farCell(ivec2 local) {
    return (cloudWindow[3].xy >> 1) + local - 256;
}

ivec2 farBlock(ivec2 cell) {
    return (cell * 2 + 1) * int(cloudResidual[3].z);
}

bool farNew(ivec2 local) {
    ivec2 shift = cloudWindow[3].zw;
    // A saturated window shift may denote a much larger teleport.
    return any(greaterThanEqual(abs(shift), ivec2(cloud_window_width)))
           || any(greaterThanEqual(uvec2(local + (shift >> 1)), uvec2(512)));
}

// Fill only the portion of the sample not already occupied by a plume.
// Keep the condensate and type premultiplied by the new coverage.
void addDeck(inout vec4 field, vec4 air, float height_cell, float front, float water) {
    float height_above_base = cloudHeight(height_cell) - air.z;
    float inward = min(height_above_base, air.w - height_above_base);
    float deck_water = water * smoothstep(0.0, min(168.0, air.w * 0.43), inward);
    float layer = deck_water * (1.0 - field.r);
    float crest = smoothstep(0.45 * air.w, max(1.0, air.w), height_above_base);
    field.rgb += layer * vec3(1.0, 0.295 + 0.03 * rainStrength + 0.025 * saturate(thunderStrength),
                               0.075 + 0.26 * air.g + 0.42 * crest);
    field.a = max(field.a, front * clamp(inward / 128.0, 0.0, 1.0));
}
