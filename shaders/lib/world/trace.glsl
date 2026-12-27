#include "/lib/world/optical_hit.glsl"

// Walk a unit ray from a camera-relative origin, with reach in blocks.
// Glass filters the whole path, including rays that escape into the sky.
// The caller handles water as a volume rather than an opaque surface.
bool trace_world_ray(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit,
                     out vec3 transmittance) {
    transmittance = vec3(1.0);
    OpticalRay ray = OpticalRay(ray_origin, camera_to_grid(ray_origin), ray_direction, grid_inverse(ray_direction));
    ivec3 cell = ivec3(floor(ray.grid_origin));
    ivec3 step_direction = ivec3(sign(ray.direction));
    vec3 crossing_stride = abs(ray.inverse_direction);
    vec3 next_crossing = first_crossing(ray.grid_origin, ray.direction, ray.inverse_direction);
    vec3 entry_normal = vec3(0.0);
    float entry_distance = 0.0;
    while (entry_distance < reach && in_voxel_window(cell)) {
        // The brick pass sets one bit per potential surface, including
        // cutouts. Skip the full 4x4x4 brick only if both words are empty.
        uvec2 surfaces = optical_surfaces[local_brick_index(cell)];
        if ((surfaces.x | surfaces.y) == 0u) {
            ivec3 brick_offset = cell & 3;
            ivec3 cells_to_edge = abs(3 * max(step_direction, ivec3(0)) - brick_offset);
            vec3 brick_exit = next_crossing + vec3(cells_to_edge) * crossing_stride;
            entry_distance = min(brick_exit.x, min(brick_exit.y, brick_exit.z));
            bvec3 exit_axes = lessThanEqual(brick_exit, vec3(entry_distance));
            // Count intervening cell planes on the other axes. Force the
            // exit axes across the boundary even at grazing incidence.
            vec3 crossed_planes = floor((entry_distance - next_crossing) * abs(ray.direction)) + 1.0;
            vec3 interior_steps = clamp(crossed_planes, vec3(0.0), vec3(cells_to_edge));
            ivec3 steps = ivec3(mix(interior_steps, vec3(cells_to_edge + 1), exit_axes));
            cell += steps * step_direction;
            next_crossing += vec3(steps) * crossing_stride;
            entry_normal = -vec3(ivec3(exit_axes) * step_direction);
            continue;
        }

        float exit_distance = min(next_crossing.x, min(next_crossing.y, next_crossing.z));
        float segment_end = min(exit_distance, reach);
        int bit_index = brick_bit_index(cell & 3);
        uint occupancy = surfaces[bit_index >> 5];
        bool occupied = (occupancy & (1u << (bit_index & 31))) != 0u;
        uint record = occupied ? directory[cell_geometry_address(cell)] : 0u;
        uint kind = exit_distance > entry_distance ? geometry_kind(record) : KV_AIR;
        if (kind == KV_GLASS && cell_material(record) != MAT_ICE) {
            transmittance *= glass_transmission(record & geometry_payload, segment_end - entry_distance);
        } else if (kind != KV_AIR && kind != KV_UNKNOWN && kind != KV_WATER) {
            // Exit at the accepted face so the loop does not have to merge
            // the full OpticalHit records of cutouts and solid geometry.
            uvec2 voxel = load_voxel(cell);
            int material_id = cell_material(voxel.x);
            if (attached_faces(cell_class(voxel.x)) || material_id == MAT_FOLIAGE
                || crystal(material_id) || coral(material_id)) {
                if (cutout_hit(ray, cell, voxel, entry_distance, segment_end, surface_hit)) return true;
            } else if (entry_distance > 0.0) {
                // The starting cell has no solid entry face. Cutout planes
                // ahead of the origin are still tested above.
                float hit_distance = entry_distance;
                vec3 face_normal = entry_normal;
                bool intersects = true;
                if (kind == KV_PARTIAL || kind == KV_THIN) {
                    intersects = model_hit(shadow_handle(record), voxel.y, ray.grid_origin - vec3(cell),
                                           ray.inverse_direction, entry_distance, segment_end,
                                           face_normal, hit_distance);
                    hit_distance = max(entry_distance, hit_distance);
                }
                if (intersects && sample_optical_face(ray, cell, voxel, safeUnit(face_normal), hit_distance,
                                                      kind == KV_PARTIAL ? PARTIAL_FACE : BLOCK_FACE, surface_hit))
                    return true;
            }
        }

        // Advance all tied axes together. A cell touched only along an
        // edge or at a corner must not shorten the ray or tint its path.
        ivec3 crossed_axes = ivec3(lessThanEqual(next_crossing, vec3(exit_distance)));
        entry_normal = -vec3(crossed_axes * step_direction);
        cell += crossed_axes * step_direction;
        next_crossing += vec3(crossed_axes) * crossing_stride;
        entry_distance = exit_distance;
    }
    return false;
}

bool trace_world_ray(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit) {
    vec3 transmittance;
    return trace_world_ray(ray_origin, ray_direction, reach, surface_hit, transmittance);
}
