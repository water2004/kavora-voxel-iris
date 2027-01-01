#ifndef KV_PROBE_GRID
#define KV_PROBE_GRID
#include "/lib/core/frame_history.glsl"
#include "/lib/core/storage.glsl"
#include "/lib/core/cell.glsl"

// Draft probes scroll in world space. Filtered probes and direct
// light are indexed relative to the eye.
const ivec3 probe_extent = ivec3(64, 40, 64);
const int probe_count = probe_extent.x * probe_extent.y * probe_extent.z;
const int draft_lobe_base = 3 * probe_count;
const int direct_probe_base = draft_lobe_base + 3 * probe_count;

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

// Bit 0 moves along X, bit 1 along Y, bit 2 along Z. XOR with the
// nearest corner visits the receiver's cell first. Removing a step
// always gives a smaller index, so all shorter paths are known.
int nearest_probe_corner(vec3 fraction) {
    ivec3 high = ivec3(greaterThanEqual(fraction, vec3(0.5)));
    return high.x | (high.y << 1) | (high.z << 2);
}

// A diagonal probe can be empty even inside rock with no exposed faces.
// Require a face-connected path within the footprint. If the receiver
// itself is solid (e.g. a partial volume sample), keep the open neighbors.
bool connected_probe_corner(int steps, uint reachable) {
    uint neighbors = (1u << (steps ^ 1)) | (1u << (steps ^ 2)) | (1u << (steps ^ 4));
    return (reachable & 1u) == 0u || (reachable & neighbors) != 0u;
}
#endif
