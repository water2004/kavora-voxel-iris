#ifndef KV_LAMP_FOOTPRINT
#define KV_LAMP_FOOTPRINT
#include "/lib/world/shape_pool.glsl"
#include "/lib/light/prepared_lamp.glsl"
#include "/lib/light/probe_grid.glsl"

// The camera and the projection pass must replace exactly the energy the
// same eight probes omitted. Each vec4 spans an XY plane, X varying first.
struct LampFootprint {
    ivec3 base;
    vec4 lower_z;
    vec4 upper_z;
};

// Surface probes sit at cell centers. Bias toward the exposed half of the
// face without crossing the next center on an axis-aligned block.
vec3 surface_probe_grid(vec3 position, vec3 face_normal) {
    return position + face_normal * 0.499 - 0.5;
}

// Return the unnormalized weight so shading can accumulate light in this
// same walk. Projection needs only the footprint and never fetches a lobe.
float add_probe_corner(inout LampFootprint footprint, vec3 fraction, int steps, inout uint reachable,
                       out ivec3 cell) {
    if (!connected_probe_corner(steps, reachable)) return 0.0;
    int corner = nearest_probe_corner(fraction) ^ steps;
    ivec3 offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
    cell = footprint.base + offset;
    vec3 axis_weight = mix(1.0 - fraction, fraction, vec3(offset));
    float weight = axis_weight.x * axis_weight.y * axis_weight.z;
    if (weight <= 0.0) return 0.0;
    uint kind = kind_at(cell);
    if (kind == KV_SOLID || kind == KV_UNKNOWN) return 0.0;
    reachable |= 1u << steps;
    if (corner < 4)
        footprint.lower_z[corner] = weight;
    else
        footprint.upper_z[corner - 4] = weight;
    return weight;
}

// Solid and missing corners contribute neither radiance nor weight.
float normalize_footprint(inout LampFootprint footprint, float valid_weight) {
    float scale = valid_weight > 0.0 ? 1.0 / valid_weight : 0.0;
    footprint.lower_z *= scale;
    footprint.upper_z *= scale;
    return scale;
}

float near_diffuse_share(LampFootprint footprint, ivec3 emitter, DiffuseSupport support) {
    vec3 offset = vec3(emitter - footprint.base);
    vec3 lower_squared = offset * offset;
    vec3 upper_squared = (offset - 1.0) * (offset - 1.0);
    vec4 xy_squared = vec4(lower_squared.x, upper_squared.x, lower_squared.x, upper_squared.x)
                    + vec4(lower_squared.yy, upper_squared.yy);
    float fraction = dot(footprint.lower_z, detail_fraction(support, xy_squared + lower_squared.z))
                   + dot(footprint.upper_z, detail_fraction(support, xy_squared + upper_squared.z));
    return saturate(fraction);
}
#endif
