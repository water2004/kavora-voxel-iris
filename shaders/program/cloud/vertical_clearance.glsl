#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/core/bindings.glsl"

// Exact truncated chessboard distance in brick space. Min and max
// distribute, so one 3D minimum can be computed by three 1D filters.
layout(std430, binding = KV_BIND_OCCUPANCY) readonly buffer Occupancy {
    uint bricks[];
};
layout(r8) uniform writeonly image3D clearance;

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    if (!cloud_window_moved(id.z) && !cloud_refresh_due(id.z)) return;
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
        int empty_bricks = min(31 - below, above < 0 ? max_clearance_bricks : above);
        imageStore(clearance, cloud_brick_texel(id.z, id.xy, layer),
                   vec4(min(max_clearance_bricks, empty_bricks) / 255.0));
    }
}
