#ifndef KV_PROBE_GRID
#define KV_PROBE_GRID
#include "/lib/core/storage.glsl"
#include "/lib/core/cell.glsl"
// Draft probes scroll in world space. Filtered probes and direct
// light are indexed relative to the eye.
const ivec3 probe_extent = ivec3(64, 40, 64);
const int probe_count = probe_extent.x * probe_extent.y * probe_extent.z;
const int draft_lobe_base = 3 * probe_count;
const int direct_probe_base = draft_lobe_base + 3 * probe_count;
layout(std430, binding = KV_BIND_LIGHT_GRID) buffer LightGrid {
    // xy is the actual jitter in logical UVs, zw is the active render size.
    // The external upscaler only exposes jitter for the current frame.
    vec4 light_viewport[2];
    // Two hands per frame. Zero power is an empty or unlit hand.
    vec4 hand_sources[4];
    vec4 hand_offsets[4];
    // Filtered lobe pairs, scrolling draft lobe pairs, direct light, then lamp clusters.
    uvec2 probe_data[];
};

// An invalid camera publishes a zero-sized viewport. Its successor must
// start a new screen history, even when Iris did not reset frameCounter.
bool has_view_history() {
    return frameCounter > 1 && light_viewport[1 - (frameCounter & 1)].zw == renderSize();
}

// Each pair stores (+axis, -axis). This differs from the neighbor order
// in face_step, which visits the negative face first.
uvec2 filtered_lobe_pair(int index) {
    return probe_data[index];
}

uvec2 draft_lobe_pair(int index) {
    return probe_data[draft_lobe_base + index];
}

uvec2 direct_probe(int index) {
    return probe_data[direct_probe_base + index];
}

ivec3 probe_grid_origin() {
    return ivec3(floor(eye_in_grid())) - probe_extent / 2;
}

int probe_grid_index(ivec3 probe_cell) {
    return flatten(probe_cell.xzy, probe_extent.xz);
}

int draft_probe_index(ivec3 cell) {
    ivec3 world_cell = cell + voxel_origin().xyz;
    // Shift signed world heights into an unsigned interval before wrapping across Y = 0.
    int wrapped_height = int((uint(world_cell.y) ^ 0x80000000u) % uint(probe_extent.y));
    ivec2 wrapped_xz = world_cell.xz & (probe_extent.xz - 1);
    return probe_grid_index(ivec3(wrapped_xz.x, wrapped_height, wrapped_xz.y));
}

ivec3 probe_coordinates(uvec2 invocation) {
    return ivec3(invocation.x, invocation.y / uint(probe_extent.z), invocation.y % uint(probe_extent.z));
}

bool in_probe_grid(ivec3 probe_cell) {
    return all(lessThan(uvec3(probe_cell), uvec3(probe_extent)));
}

float probe_window_weight(vec3 delta) {
    return (1.0 - smoothstep(23.0, 31.0, length(delta.xz))) * (1.0 - smoothstep(12.0, 19.0, abs(delta.y)));
}

float probe_grid_weight(ivec3 probe_cell) {
    return probe_window_weight(vec3(probe_cell - probe_extent / 2) + 0.5 - fract(eye_in_grid()));
}
#endif
