#include "/lib/world/optical_hit.glsl"
#include "/lib/world/window.glsl"

// The height of a reservoir is geometric. Its color comes from the
// water cell, not the opaque face atlas.
OpticalHit water_hit(OpticalRay ray, ivec3 cell, float travel, vec3 normal, uvec2 voxel) {
    vec3 point = ray.camera_relative_origin + travel * ray.direction;
    return OpticalHit(point, normal, cell_color(voxel.x), vec2(0.0), -1.0, vec3(0.0), vec3(0.0), voxel, cell, 0.0, uvec2(0u), 0.0);
}

// Optical queries either look for a surface or resume on the far side
// of glass. At the last bend still resolve water, but keep any remaining
// glass on the straight, attenuated path.
const int surface_query = 0;
const int interface_query = 1;
const int transmitted_query = 2;

// Count intervening planes on the other axes, crossing all tied
// boundaries on a corner. Both paths use the same DDA arithmetic.
void leave_empty_brick(inout ivec3 cell, inout vec3 next_crossing, out float entry_distance, out vec3 entry_normal,
                       vec3 direction, ivec3 step_direction, vec3 crossing_stride) {
    ivec3 brick_offset = cell & 3;
    ivec3 cells_to_edge = abs(3 * max(step_direction, ivec3(0)) - brick_offset);
    vec3 brick_exit = next_crossing + vec3(cells_to_edge) * crossing_stride;
    entry_distance = min(brick_exit.x, min(brick_exit.y, brick_exit.z));
    bvec3 exit_axes = lessThanEqual(brick_exit, vec3(entry_distance));
    vec3 crossed_planes = floor((entry_distance - next_crossing) * abs(direction)) + 1.0;
    vec3 interior_steps = clamp(crossed_planes, vec3(0.0), vec3(cells_to_edge));
    ivec3 steps = ivec3(mix(interior_steps, vec3(cells_to_edge + 1), exit_axes));
    cell += steps * step_direction;
    next_crossing += vec3(steps) * crossing_stride;
    entry_normal = -vec3(ivec3(exit_axes) * step_direction);
}

void cross_cell(inout ivec3 cell, inout vec3 next_crossing, out vec3 entry_normal, float exit_distance,
                ivec3 step_direction, vec3 crossing_stride) {
    // A corner contact has zero length and must not tint the ray.
    ivec3 crossed_axes = ivec3(lessThanEqual(next_crossing, vec3(exit_distance)));
    entry_normal = -vec3(crossed_axes * step_direction);
    cell += crossed_axes * step_direction;
    next_crossing += vec3(crossed_axes) * crossing_stride;
}

// A screen hit bounds the search but can miss a foreground surface.
// Check one mask per brick until a cell needs a real intersection.
// If a cutout rejects the hit, resume at the next cell.
bool next_transmission_candidate(OpticalRay ray, float reach, inout ivec3 cell, inout vec3 next_crossing,
                                 inout float entry_distance, inout vec3 entry_normal, out float exit_distance) {
    ivec3 step_direction = ivec3(sign(ray.direction));
    vec3 crossing_stride = abs(ray.inverse_direction);
    while (entry_distance < reach && in_voxel_window(cell)) {
        uvec2 mask = optical_boundaries[local_brick_index(cell)];
        if ((mask.x | mask.y) == 0u) {
            leave_empty_brick(cell, next_crossing, entry_distance, entry_normal, ray.direction, step_direction,
                              crossing_stride);
            continue;
        }
        ivec3 brick = cell >> 2;
        do {
            exit_distance = min(next_crossing.x, min(next_crossing.y, next_crossing.z));
            int bit = brick_bit_index(cell & 3);
            if (exit_distance > entry_distance && (mask[bit >> 5] & (1u << (bit & 31))) != 0u)
                return true;
            if (exit_distance >= reach) return false;
            cross_cell(cell, next_crossing, entry_normal, exit_distance, step_direction, crossing_stride);
            entry_distance = exit_distance;
        } while ((cell >> 2) == brick);
    }
    return false;
}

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
        float exit_distance;
        bool occupied = true;
        if (exiting_glass) {
            if (!next_transmission_candidate(ray, reach, cell, next_crossing, entry_distance, entry_normal,
                                             exit_distance))
                return false;
        } else {
            // Short, incoherent rays favour the single-loop walk.
            uvec2 surfaces = optical_surfaces[local_brick_index(cell)];
            if ((surfaces.x | surfaces.y) == 0u) {
                leave_empty_brick(cell, next_crossing, entry_distance, entry_normal, ray.direction, step_direction,
                                  crossing_stride);
                continue;
            }
            exit_distance = min(next_crossing.x, min(next_crossing.y, next_crossing.z));
            int bit = brick_bit_index(cell & 3);
            occupied = (surfaces[bit >> 5] & (1u << (bit & 31))) != 0u;
        }

        float segment_end = min(exit_distance, reach);
        uint record = occupied ? directory[cell_geometry_address(cell)] : 0u;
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
                if (intersects && sample_optical_face(ray, cell, voxel, safe_normalize(face_normal), hit_distance,
                                                      kind == KV_PARTIAL ? PARTIAL_FACE : BLOCK_FACE, surface_hit))
                    return true;
            }
        }

        cross_cell(cell, next_crossing, entry_normal, exit_distance, step_direction, crossing_stride);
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
