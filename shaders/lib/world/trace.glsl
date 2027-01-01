#include "/lib/world/optical_hit.glsl"
#include "/lib/world/window.glsl"

// The height of a reservoir is geometric. Its color comes from the
// water cell, not the opaque face atlas.
OpticalHit water_hit(OpticalRay ray, ivec3 cell, float travel, vec3 normal, uvec2 voxel) {
    vec3 point = ray.camera_relative_origin + travel * ray.direction;
    return OpticalHit(point, normal, cell_color(voxel.x), vec2(0.0), -1.0, vec3(0.0), vec3(0.0),
                      voxel, cell, 0.0, uvec2(0u), 0.0);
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
    OpticalRay ray = optical_ray(ray_origin, ray_direction);
    OpticalTraversal walk = start_traversal(ray);
    // Unlike a free ray, a window exit can lie directly on the face
    // of a neighboring solid. A negative axis takes a zero-length DDA
    // step first. A positive axis starts in the neighbor immediately.
    if (exiting_glass)
        walk.entry_normal = -max(sign(ray.direction), vec3(0.0)) * vec3(equal(fract(ray.grid_origin), vec3(0.0)));
    while (walk.entry_distance < reach && in_voxel_window(walk.cell)) {
        float exit_distance;
        bool occupied = true;
        if (exiting_glass) {
            if (!next_occupied_cell(ray, reach, walk, exit_distance))
                return false;
        } else {
            // Short, incoherent rays favour the single-loop walk.
            uvec2 surfaces = optical_surfaces[local_brick_index(walk.cell)];
            if ((surfaces.x | surfaces.y) == 0u) {
                leave_empty_brick(ray, walk);
                continue;
            }
            exit_distance = min(walk.next_crossing.x, min(walk.next_crossing.y, walk.next_crossing.z));
            occupied = brick_contains(surfaces, walk.cell);
        }

        ivec3 cell = walk.cell;
        float segment_end = min(exit_distance, reach);
        uint record = occupied ? directory[cell_geometry_address(cell)] : 0u;
        uint kind = exit_distance > walk.entry_distance ? geometry_kind(record) : KV_AIR;
        if (kind == KV_GLASS && is_window_glass(cell_material(record))) {
            if (query == interface_query) {
                uvec2 voxel = load_voxel(cell);
                WindowSpan pane = window_span(voxel.y, ray.grid_origin - vec3(cell), ray.inverse_direction);
                float entry = max(walk.entry_distance, pane.entry);
                if (entry > 0.0 && entry < min(pane.exit_at, segment_end)
                    && sample_optical_face(ray, cell, voxel, pane.entry_normal, entry, BLOCK_FACE, surface_hit))
                    return true;
            } else {
                transmittance *= glass_transmission(record & geometry_payload, segment_end - walk.entry_distance);
            }
        } else if (exiting_glass && kind == KV_WATER) {
            float level = float(cell.y) + water_surface_height(cell);
            float entry = walk.entry_distance;
            vec3 normal = walk.entry_normal;
            if (ray.grid_origin.y + walk.entry_distance * ray.direction.y > level) {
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
                || is_amethyst_growth(material_id) || is_coral(material_id)) {
                if (cutout_hit(ray, cell, voxel, walk.entry_distance, segment_end, surface_hit)) return true;
            } else if (walk.entry_distance > 0.0 || exiting_glass) {
                float hit_distance = walk.entry_distance;
                vec3 face_normal = walk.entry_normal;
                bool intersects = true;
                if (kind == KV_PARTIAL || kind == KV_THIN) {
                    intersects = model_hit(shadow_handle(record), voxel.y, ray.grid_origin - vec3(cell),
                                           ray.inverse_direction, walk.entry_distance, segment_end,
                                           face_normal, hit_distance);
                    hit_distance = max(walk.entry_distance, hit_distance);
                }
                if (intersects && sample_optical_face(ray, cell, voxel, safe_normalize(face_normal), hit_distance,
                                                      kind == KV_PARTIAL ? PARTIAL_FACE : BLOCK_FACE, surface_hit))
                    return true;
            }
        }

        cross_cell(ray, walk, exit_distance);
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
