#ifndef KV_SURFACE_GRID
#define KV_SURFACE_GRID
#include "/lib/light/probe_grid.glsl"

// A sample lives on the solid side. Only interpolate coplanar faces with
// the same orientation. Empty slots contain no radiance or confidence.
int face_address(ivec3 owner, int axis) {
    return surface_base + 3 * draftIndex(owner) + axis;
}

int normal_axis(vec3 face) {
    vec3 alignment = abs(face);
    if (alignment.x >= max(alignment.y, alignment.z)) return 0;
    return alignment.y >= alignment.z ? 1 : 2;
}

ivec3 face_offset(int axis, int side) {
    ivec3 offset = ivec3(0);
    offset[axis] = side == 0 ? 1 : -1;
    return offset;
}

// The camera does not own diffuse light on static geometry. Blocks with
// a planar surface have a dedicated gather. Other captured shapes receive
// the local directional probe field on their visible side. Screen rays
// cover dynamic or missing geometry and the part outside the world cache.
struct DiffuseReceiver {
    float world_weight;
    bool planar;
};

DiffuseReceiver diffuse_receiver(vec3 position, vec3 face, int material_id) {
    DiffuseReceiver screen = DiffuseReceiver(0.0, false);
    if (!trace_diffuse || material_id == MAT_ENTITY || material_id == MAT_HAND) return screen;
    float coverage = probeCoverage(position);
    if (coverage <= 0.0) return screen;
    ivec3 owner = ivec3(floor(cellSpace(position) - 0.026 * face));
    if (!inGrid(owner - gridBase())) return screen;
    uint kind = kind_at(owner);
    if (kind == KV_UNKNOWN || kind == KV_AIR) return screen;
    int axis = normal_axis(face);
    bool planar = kind == KV_SOLID && abs(face[axis]) >= 0.999;
    if (planar) {
        uint entry = probeData[face_address(owner, axis)][int(face[axis] < 0.0)];
        planar = (entry >> 24u) != 0u;
    }
    return DiffuseReceiver(coverage, planar);
}
#endif
