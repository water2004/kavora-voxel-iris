#include "/lib/world/traversal.glsl"

// An underground shadow map can contain the underside of a roof without
// its exterior. Sky light selects uncertain beams, never their visibility.
// Check only the contact region: once the penumbra is wider than the
// sampling footprint a single ray can no longer represent the solar disc.
vec3 resolve_beam(vec3 mapped, vec3 position, vec3 direction, float sky_access, float footprint) {
    const float sky_level = 1.0 / 15.0;
    if (!is_overworld || sky_access >= sky_level || peak(mapped) <= 0.0 || footprint <= 0.0) return mapped;
    float reach = 2.0 * footprint / penumbra_slope;
    OpticalRay ray = optical_ray(position, direction);
    OpticalTraversal walk = start_traversal(ray);
    float exit_distance;
    while (next_occupied_cell(ray, reach, walk, exit_distance)) {
        // Cutouts, translucent media and partial models keep their mapped visibility.
        if (kind_at(walk.cell) == KV_SOLID) {
            vec3 hit = position + direction * walk.entry_distance;
            float support = min(voxel_support(position), voxel_support(hit));
            float contact = 1.0 - smoothstep(0.5 * reach, reach, walk.entry_distance);
            float confidence = contact * support * (1.0 - smoothstep(0.0, sky_level, sky_access));
            return mapped * (1.0 - confidence);
        }
        cross_cell(ray, walk, exit_distance);
    }
    return mapped;
}
