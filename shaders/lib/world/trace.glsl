#include "/lib/world/optical_hit.glsl"
#include "/lib/world/window.glsl"

// The height of a reservoir is geometric. Its color comes from the
// water cell, not the opaque face atlas.
OpticalHit water_hit(OpticalRay ray, ivec3 cell, float travel, vec3 normal, uvec2 voxel) {
    vec3 point = ray.camera_relative_origin + travel * ray.direction;
    return OpticalHit(point, normal, cell_color(voxel.x), vec2(0.0), -1.0, vec3(0.0), vec3(0.0), voxel, cell, 0.0, 0.0);
}

// Optical queries either look for a surface or resume on the far side
// of glass. At the last bend still resolve water, but keep any remaining
// glass on the straight, attenuated path.
const int surface_query = 0;
const int interface_query = 1;
const int transmitted_query = 2;

// Walk a unit ray from a camera-relative origin, with reach in blocks.
// Reflection and indirect rays continue straight; the camera's transmitted
// path can request the next interface and restart at its analytic exit.
bool trace_world_ray(vec3 ray_origin, vec3 ray_direction, float reach, int query,
                     out OpticalHit surface_hit, out vec3 transmittance) {
    bool exiting_glass = query != surface_query;
    transmittance = vec3(1.0);
    OpticalRay ray = OpticalRay(ray_origin, camera_to_grid(ray_origin), ray_direction, grid_inverse(ray_direction));
    ivec3 cell = ivec3(floor(ray.grid_origin));
    ivec3 step_direction = ivec3(sign(ray.direction));
    vec3 crossing_stride = abs(ray.inverse_direction);
    vec3 next_crossing = first_crossing(ray.grid_origin, ray.direction, ray.inverse_direction);
    // Unlike a free ray, a window exit can lie directly on the face
    // of a neighboring solid. A negative axis takes a zero-length DDA
    // step first. A positive axis starts in the neighbor immediately.
    vec3 entry_normal = exiting_glass ? -max(sign(ray.direction), vec3(0.0))
                                      * vec3(equal(fract(ray.grid_origin), vec3(0.0))) : vec3(0.0);
    float entry_distance = 0.0;
    while (entry_distance < reach && in_voxel_window(cell)) {
        // The brick pass sets one bit per potential surface, including
        // cutouts. Only transmitted paths also need the water surface.
        int brick = local_brick_index(cell);
        uvec2 surfaces = optical_surfaces[brick];
        bool check_water = exiting_glass && (brick_flags[brick] & brick_has_water) != 0u;
        if (!check_water && (surfaces.x | surfaces.y) == 0u) {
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
        uint record = (occupied || check_water) ? directory[cell_geometry_address(cell)] : 0u;
        uint kind = exit_distance > entry_distance ? geometry_kind(record) : KV_AIR;
        if (kind == KV_GLASS && is_window_glass(cell_material(record))) {
            if (query == interface_query) {
                uvec2 voxel = load_voxel(cell);
                WindowSpan pane = window_span(voxel.y, ray.grid_origin - vec3(cell), ray.inverse_direction);
                float entry = max(entry_distance, pane.entry);
                if (entry > 0.0 && entry < min(pane.exit_at, segment_end)
                    && sample_optical_face(ray, cell, voxel, pane.entry_normal, entry, BLOCK_FACE, surface_hit))
                    return true;
            } else {
                transmittance *= glass_transmission(record & geometry_payload, segment_end - entry_distance);
            }
        } else if (exiting_glass && kind == KV_WATER) {
            float level = float(cell.y) + water_surface_height(cell);
            float entry = entry_distance;
            vec3 normal = entry_normal;
            if (ray.grid_origin.y + entry_distance * ray.direction.y > level) {
                entry = ray.direction.y < 0.0 ? (level - ray.grid_origin.y) * ray.inverse_direction.y : segment_end;
                normal = vec3(0.0, 1.0, 0.0);
            }
            if (entry > 0.0 && entry < segment_end) {
                surface_hit = water_hit(ray, cell, entry, normal, load_voxel(cell));
                return true;
            }
        } else if (kind != KV_AIR && kind != KV_UNKNOWN && kind != KV_WATER) {
            // Exit at the accepted face so the loop does not have to merge
            // the full OpticalHit records of cutouts and solid geometry.
            uvec2 voxel = load_voxel(cell);
            int material_id = cell_material(voxel.x);
            if (attached_faces(cell_class(voxel.x)) || material_id == MAT_FOLIAGE
                || crystal(material_id) || coral(material_id)) {
                if (cutout_hit(ray, cell, voxel, entry_distance, segment_end, surface_hit)) return true;
            } else if (entry_distance > 0.0 || exiting_glass) {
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

bool trace_world_ray(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit,
                     out vec3 transmittance) {
    return trace_world_ray(ray_origin, ray_direction, reach, surface_query, surface_hit, transmittance);
}

bool trace_world_ray(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit) {
    vec3 transmittance;
    return trace_world_ray(ray_origin, ray_direction, reach, surface_hit, transmittance);
}
