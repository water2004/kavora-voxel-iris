#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/core/bindings.glsl"

// Filter X then Z. The image wraps in both directions. Reading across a
// seam can only shorten a safe step, never hide an occupied brick.
#ifdef HORIZONTAL
layout(r8) uniform readonly image3D clearance;
layout(std430, binding = KV_BIND_DIST_SCRATCH) writeonly buffer DistanceScratch {
    float horizontal[];
};

float clearance_at(ivec3 texel, int offset) {
    texel.x = (texel.x + offset) & (cloud_brick_width - 1);
    return imageLoad(clearance, texel).r;
}

void store_clearance(ivec3 texel, float value) {
    horizontal[cloud_brick_index(texel)] = value;
}
#else
layout(std430, binding = KV_BIND_DIST_SCRATCH) readonly buffer DistanceScratch {
    float horizontal[];
};
layout(r8) uniform writeonly image3D clearance;

float clearance_at(ivec3 texel, int offset) {
    texel.y = (texel.y + offset) & (cloud_brick_width - 1);
    return horizontal[cloud_brick_index(texel)];
}

void store_clearance(ivec3 texel, float value) {
    imageStore(clearance, texel, vec4(value));
}
#endif

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    int level = id.z / cloud_brick_layers;
    if (!cloud_window_moved(level) && !cloud_refresh_due(level)) return;
    float normalized_clearance = clearance_at(id, 0);
    for (int neighbor_index = 1; neighbor_index < max_clearance_bricks; neighbor_index++) {
        float offset = float(neighbor_index) / 255.0;
        if (normalized_clearance <= offset) break;
        float nearest = min(clearance_at(id, neighbor_index), clearance_at(id, -neighbor_index));
        normalized_clearance = min(normalized_clearance, max(offset, nearest));
    }
    store_clearance(id, normalized_clearance);
}
