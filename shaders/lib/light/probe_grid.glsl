#ifndef KV_PROBE_GRID
#define KV_PROBE_GRID
#include "/lib/core/storage.glsl"
#include "/lib/core/cell.glsl"
// Draft probes scroll in world space. Filtered probes, direct light and
// the current frame's lamp lists are indexed relative to the eye.
const ivec3 gridSize = ivec3(64, 40, 64);
const int probeCount = gridSize.x * gridSize.y * gridSize.z;
const int draftBase = 3 * probeCount;
const int directBase = draftBase + 3 * probeCount;
layout(std430, binding = KV_BIND_LIGHT_GRID) buffer LightGrid {
    // xy is the actual jitter in logical UVs, zw is the active render size.
    // The external upscaler only exposes jitter for the current frame.
    vec4 light_viewport[2];
    // Two hands per frame. Zero power is an empty or unlit hand.
    vec4 hand_sources[4];
    vec4 hand_offsets[4];
    uvec2 probeData[];
};
uvec2 filteredLobe(int index) {
    return probeData[index];
}

uvec2 draftLobe(int index) {
    return probeData[draftBase + index];
}

uvec2 directProbe(int index) {
    return probeData[directBase + index];
}

// The same storage serves two mutually exclusive tile layouts. Dense
// tiles keep their short-range light list. Sparse tiles already know
// their lights and can spend these words on intervening geometry.
const int lamp_pairs_per_probe = 24;
const int lamp_list_capacity = 2 * lamp_pairs_per_probe - 1;

// The optional surface grid follows the lamp lists, in world-slot order.
const int surface_base = directBase + (1 + lamp_pairs_per_probe) * probeCount;

int lamp_list_base(int probe_index) {
    return directBase + probeCount + lamp_pairs_per_probe * probe_index;
}

void store_geometry(int base, int word, ivec3 cell, uint kind) {
    uint entry = uint(cell.x | (cell.y << 8) | (cell.z << 16)) | (kind << 24u);
    probeData[base + word / 2][word & 1] = entry;
}

void load_geometry(int base, int word, out ivec3 cell, out uint kind) {
    uint entry = probeData[base + word / 2][word & 1];
    cell = ivec3((uvec3(entry) >> uvec3(0, 8, 16)) & 255u);
    kind = entry >> 24u;
}

// Sparse layout: one range per light followed by occupied cells
// in the shaft between receiver and emitter. A range is published
// only when complete. All addresses are word offsets within the probe.
ivec2 obstacle_range(int base, int light) {
    uint range = probeData[base + light / 2][light & 1];
    return ivec2(range & 65535u, range >> 16u);
}

void store_obstacle_range(int base, int light, int begin, int end) {
    probeData[base + light / 2][light & 1] = uint(begin | (end << 16));
}

// The six spare bytes in the filtered lobes encode two 24-light masks
// or three masks of eight lights. A missing proof always traces the ray.
struct BeamMasks {
    uint clear_path;
    uint opaque;
    uint cubes_only;
};

uvec2 beam_payload(BeamMasks masks, int axis) {
    uvec2 paths = uvec2(masks.clear_path, masks.opaque);
    if (axis == 1) paths |= uvec2(masks.cubes_only << 8u, 0u);
    return (paths >> (8 * axis)) << 24u;
}

BeamMasks read_beam_masks(int probe_index, bool dense) {
    int first_lobe = 3 * probe_index;
    uvec2 paths = filteredLobe(first_lobe) >> 24u;
    uvec2 middle = filteredLobe(first_lobe + 1) >> 24u;
    if (!dense) return BeamMasks(paths.x, paths.y, middle.x);
    paths |= (middle << 8u) | ((filteredLobe(first_lobe + 2) >> 24u) << 16u);
    return BeamMasks(paths.x, paths.y, 0u);
}

ivec3 gridBase() {
    return ivec3(floor(eyePoint())) - gridSize / 2;
}

int gridIndex(ivec3 probe_cell) {
    return flatten(probe_cell.xzy, gridSize.xz);
}

int draftIndex(ivec3 cell) {
    ivec3 world_cell = cell + cellOrigin().xyz;
    // Shift signed world heights into an unsigned interval before wrapping across Y = 0.
    int wrapped_height = int((uint(world_cell.y) ^ 0x80000000u) % uint(gridSize.y));
    return gridIndex(ivec3(world_cell.x & (gridSize.x - 1), wrapped_height, world_cell.z & (gridSize.z - 1)));
}

ivec3 probe_coordinates(uvec2 invocation) {
    return ivec3(invocation.x, invocation.y / uint(gridSize.z), invocation.y % uint(gridSize.z));
}

bool inGrid(ivec3 probe_cell) {
    return all(lessThan(uvec3(probe_cell), uvec3(gridSize)));
}

float probeCoverage(vec3 delta) {
    return (1.0 - smoothstep(23.0, 31.0, length(delta.xz))) * (1.0 - smoothstep(12.0, 19.0, abs(delta.y)));
}

float gridCoverage(ivec3 probe_cell) {
    return probeCoverage(vec3(probe_cell - gridSize / 2) + 0.5 - fract(eyePoint()));
}
#endif
