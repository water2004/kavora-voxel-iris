#ifndef KV_PROBE_GRID
#define KV_PROBE_GRID
#include "/lib/core/storage.glsl"
#include "/lib/core/cell.glsl"
// Draft probes scroll in world space. Filtered probes and direct
// light are indexed relative to the eye.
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

// An invalid camera publishes a zero-sized viewport. Its successor must
// start a new screen history, even when Iris did not reset frameCounter.
bool has_view_history() {
    return frameCounter > 1 && light_viewport[1 - (frameCounter & 1)].zw == renderSize();
}

uvec2 filteredLobe(int index) {
    return probeData[index];
}

uvec2 draftLobe(int index) {
    return probeData[draftBase + index];
}

uvec2 directProbe(int index) {
    return probeData[directBase + index];
}

// Two bits per light encode the clear and opaque proofs. A missing
// proof always evaluates visibility at the surface.
struct BeamMasks {
    uint clear_path;
    uint opaque;
};

uvec2 beam_payload(BeamMasks masks, int axis) {
    return (uvec2(masks.clear_path, masks.opaque) >> (8 * axis)) << 24u;
}

BeamMasks read_beam_masks(int probe_index, bool dense) {
    int first_lobe = 3 * probe_index;
    uvec2 paths = filteredLobe(first_lobe) >> 24u;
    if (dense) {
        paths |= ((filteredLobe(first_lobe + 1) >> 24u) << 8u)
                 | ((filteredLobe(first_lobe + 2) >> 24u) << 16u);
    }
    return BeamMasks(paths.x, paths.y);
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
