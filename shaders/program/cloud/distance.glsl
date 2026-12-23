#include "/lib/cloud/cloud_grid.glsl"

// Exact truncated chessboard distance in brick space. Min and max
// distribute, so one 3D minimum can be computed by three 1D filters.
// The torus can add a closer neighbour at the border, never remove one.
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_OCCUPANCY) readonly buffer Occupancy {
    uint bricks[];
};
layout(r8) uniform image3D clearance;
layout(std430, binding = KV_BIND_DIST_SCRATCH) buffer DistanceScratch {
    float horizontal[];
};
const int MAX_CLEARANCE_CELLS = 10;

#ifdef VERTICAL
void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    if (!cloudDirty(id.z) && !cloudRefresh(id.z)) return;
    int base = id.z * 32;
    uint column = 0u;
    for (int layer_index = 0; layer_index < 32; layer_index++)
        if (bricks[flatten(ivec3(id.xy, base + layer_index), ivec2(64))] != 0u) column |= 1u << layer_index;
    for (int layer_index = 0; layer_index < 32; layer_index++) {
        int below = findMSB(column << (31 - layer_index));
        int above = findLSB(column >> layer_index);
        int empty_cells = min(31 - below, above < 0 ? MAX_CLEARANCE_CELLS : above);
        imageStore(clearance, ivec3(id.xy, base + layer_index),
                   vec4(min(MAX_CLEARANCE_CELLS, empty_cells) / 255.0));
    }
}
#else
float neighbour(ivec3 id, int neighbor_index) {
#ifdef HORIZONTAL
    id.x = (id.x + neighbor_index) & 63;
    return imageLoad(clearance, id).r;
#else
    id.y = (id.y + neighbor_index) & 63;
    return horizontal[flatten(id, ivec2(64))];
#endif
}

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    if (!cloudDirty(id.z >> 5) && !cloudRefresh(id.z >> 5)) return;
    float empty_cells = neighbour(id, 0);
    for (int neighbor_index = 1; neighbor_index < MAX_CLEARANCE_CELLS; neighbor_index++) {
        float offset = float(neighbor_index) / 255.0;
        if (empty_cells <= offset) break;
        empty_cells =
            min(empty_cells, max(offset, min(neighbour(id, neighbor_index), neighbour(id, -neighbor_index))));
    }
#ifdef HORIZONTAL
    horizontal[flatten(id, ivec2(64))] = empty_cells;
#else
    imageStore(clearance, id, vec4(empty_cells));
#endif
}
#endif
