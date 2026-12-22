#include "/lib/cloud/cloud_grid.glsl"

// Exact truncated chessboard distance in brick space. Min and max
// distribute, so one 3D minimum can be computed by three 1D filters.
// The torus can add a closer neighbour at the border, never remove one.
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_OCCUPANCY) readonly buffer Occupancy { uint bricks[]; };
layout(r8) uniform image3D clearance;
layout(std430, binding = KV_BIND_DIST_SCRATCH) buffer DistanceScratch { float horizontal[]; };
const int CAP = 10;

#ifdef VERTICAL
void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    if (!cloudDirty(id.z) && !cloudRefresh(id.z)) return;
    int base = id.z*32;
    uint column = 0u;
    for (int k = 0; k<32; k++)
        if (bricks[flatten(ivec3(id.xy, base+k), ivec2(64))] != 0u) column |= 1u<<k;
    for (int k = 0; k<32; k++) {
        int below = findMSB(column<<(31-k));
        int above = findLSB(column>>k);
        int d = min(31-below, above<0?CAP:above);
        imageStore(clearance, ivec3(id.xy, base+k), vec4(min(CAP, d)/255.0));
    }
}
#else
float neighbour(ivec3 id, int i) {
#ifdef HORIZONTAL
    id.x = (id.x+i)&63;
    return imageLoad(clearance, id).r;
#else
    id.y = (id.y+i)&63;
    return horizontal[flatten(id, ivec2(64))];
#endif
}
void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    if (!cloudDirty(id.z>>5) && !cloudRefresh(id.z>>5)) return;
    float d = neighbour(id, 0);
    for (int i = 1; i<CAP; i++) {
        float offset = float(i)/255.0;
        if (d <= offset) break;
        d = min(d, max(offset, min(neighbour(id, i), neighbour(id, -i))));
    }
#ifdef HORIZONTAL
    horizontal[flatten(id, ivec2(64))] = d;
#else
    imageStore(clearance, id, vec4(d));
#endif
}
#endif
