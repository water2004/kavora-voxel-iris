#ifndef KV_LAMP_CLUSTER
#define KV_LAMP_CLUSTER
#include "/lib/light/probe_grid.glsl"
#include "/lib/light/lamp_cache.glsl"

// Reuse the beam walk across pixels in a receiver cell. One bit per
// emitter in the same order as the beam masks. An incomplete cluster
// always uses the full brick walk, even in a scene of all emitters.
const float minimum_lamp_cosine = 0.001;
const int cluster_capacity = 64;
const int cluster_masks = 7; // all directions and six axial half-spaces
const int cluster_pairs = cluster_masks + cluster_capacity / 4;

int cluster_base(int probe_index) {
    return directBase + probeCount + cluster_pairs * probe_index;
}

// A dense query spans at most four source bricks per axis. Offsets
// from the tile's apron fit exactly in one nibble per coordinate.
uint cluster_offset(ivec3 receiver, ivec3 lamp) {
    ivec3 offset = lamp - near_list_origin(receiver);
    return uint(offset.x | (offset.y << 4) | (offset.z << 8));
}

ivec3 cluster_source(int address, ivec3 receiver, int ordinal) {
    uint pair = probeData[address + cluster_masks + ordinal / 4][(ordinal >> 1) & 1];
    uint offset = pair >> ((ordinal & 1) * 16);
    return near_list_origin(receiver) + ivec3((uvec3(offset) >> uvec3(0, 4, 8)) & 15u);
}

// The residual component bounds every positive cosine for a light
// behind this axis. For sloped faces use the full list.
uvec2 cluster_mask(int address, vec3 normal, uvec2 all_lamps) {
    vec3 axes = abs(normal);
    int axis = axes.x > axes.y ? 0 : 1;
    if (axes.z > axes[axis]) axis = 2;
    axes[axis] = 0.0;
    if (dot(axes, axes) >= minimum_lamp_cosine * minimum_lamp_cosine) return all_lamps;
    return probeData[address + 1 + 2 * axis + int(normal[axis] < 0.0)];
}
#endif
