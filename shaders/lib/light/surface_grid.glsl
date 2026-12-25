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

float surface_coverage(vec3 position, vec3 face, int material_id) {
    if (!trace_diffuse || material_id == MAT_ENTITY || material_id == MAT_HAND) return 0.0;
    float coverage = probeCoverage(position);
    if (coverage <= 0.0) return 0.0;
    int axis = normal_axis(face);
    if (abs(face[axis]) < 0.999) return 0.0;
    ivec3 owner = ivec3(floor(cellSpace(position) - 0.026 * face));
    if (!inGrid(owner - gridBase())) return 0.0;
    uint entry = probeData[face_address(owner, axis)][int(face[axis] < 0.0)];
    return (entry >> 24u) != 0u ? coverage : 0.0;
}
#endif
