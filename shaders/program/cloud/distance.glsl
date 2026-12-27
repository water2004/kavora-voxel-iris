#include "/lib/cloud/cloud_grid.glsl"

// Exact truncated chessboard distance in brick space. Min and max
// distribute, so one 3D minimum can be computed by three 1D filters.
// The torus can add a closer neighbour at the border, never remove one.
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
    // One 32-bit word covers a full column of 4x4x4 bricks in this level.
    uint column = 0u;
    for (int layer = 0; layer < cloud_brick_layers; layer++) {
        ivec3 texel = cloud_brick_texel(id.z, id.xy, layer);
        if (bricks[cloud_brick_index(texel)] != 0u) column |= 1u << layer;
    }
    for (int layer = 0; layer < cloud_brick_layers; layer++) {
        // Align the current layer to bit 31 for the downward search.
        int below = findMSB(column << (31 - layer));
        int above = findLSB(column >> layer);
        int empty_cells = min(31 - below, above < 0 ? MAX_CLEARANCE_CELLS : above);
        imageStore(clearance, cloud_brick_texel(id.z, id.xy, layer),
                   vec4(min(MAX_CLEARANCE_CELLS, empty_cells) / 255.0));
    }
}
#else
float neighbour(ivec3 id, int neighbor_index) {
#ifdef HORIZONTAL
    id.x = (id.x + neighbor_index) & (cloud_brick_width - 1);
    return imageLoad(clearance, id).r;
#else
    id.y = (id.y + neighbor_index) & (cloud_brick_width - 1);
    return horizontal[cloud_brick_index(id)];
#endif
}

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    int level = id.z / cloud_brick_layers;
    if (!cloudDirty(level) && !cloudRefresh(level)) return;
    float empty_cells = neighbour(id, 0);
    for (int neighbor_index = 1; neighbor_index < MAX_CLEARANCE_CELLS; neighbor_index++) {
        float offset = float(neighbor_index) / 255.0;
        if (empty_cells <= offset) break;
        empty_cells =
            min(empty_cells, max(offset, min(neighbour(id, neighbor_index), neighbour(id, -neighbor_index))));
    }
#ifdef HORIZONTAL
    horizontal[cloud_brick_index(id)] = empty_cells;
#else
    imageStore(clearance, id, vec4(empty_cells));
#endif
}
#endif
