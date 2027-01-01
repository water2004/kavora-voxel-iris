#ifndef KV_WORLD_TRAVERSAL
#define KV_WORLD_TRAVERSAL
#include "/lib/world/scene.glsl"

// The same ray in two coordinate systems. DDA uses the voxel window,
// while shading needs camera-relative positions. Distances are in blocks.
struct OpticalRay {
    vec3 camera_relative_origin;
    vec3 grid_origin;
    vec3 direction;
    vec3 inverse_direction;
    ivec3 step_direction;
    vec3 crossing_stride;
};

// A step changes both the addressed cell and the interval to test.
// Keep those changes together when skipping a brick or rejecting a cutout.
struct OpticalTraversal {
    ivec3 cell;
    vec3 next_crossing;
    float entry_distance;
    vec3 entry_normal;
};

OpticalRay optical_ray(vec3 origin, vec3 direction) {
    vec3 inverse_direction = grid_inverse(direction);
    return OpticalRay(origin, camera_to_grid(origin), direction, inverse_direction,
                      ivec3(sign(direction)), abs(inverse_direction));
}

OpticalTraversal start_traversal(OpticalRay ray) {
    return OpticalTraversal(ivec3(floor(ray.grid_origin)),
                            first_crossing(ray.grid_origin, ray.direction, ray.inverse_direction),
                            0.0, vec3(0.0));
}

// Count intervening planes on the other axes, crossing all tied
// boundaries on a corner. Both paths use the same DDA arithmetic.
void leave_empty_brick(OpticalRay ray, inout OpticalTraversal walk) {
    ivec3 brick_offset = walk.cell & (brick_edge - 1);
    ivec3 cells_to_edge = abs((brick_edge - 1) * max(ray.step_direction, ivec3(0)) - brick_offset);
    vec3 brick_exit = walk.next_crossing + vec3(cells_to_edge) * ray.crossing_stride;
    walk.entry_distance = min(brick_exit.x, min(brick_exit.y, brick_exit.z));
    bvec3 exit_axes = lessThanEqual(brick_exit, vec3(walk.entry_distance));
    vec3 crossed_planes = floor((walk.entry_distance - walk.next_crossing) * abs(ray.direction)) + 1.0;
    vec3 interior_steps = clamp(crossed_planes, vec3(0.0), vec3(cells_to_edge));
    ivec3 steps = ivec3(mix(interior_steps, vec3(cells_to_edge + 1), exit_axes));
    walk.cell += steps * ray.step_direction;
    walk.next_crossing += vec3(steps) * ray.crossing_stride;
    walk.entry_normal = -vec3(ivec3(exit_axes) * ray.step_direction);
}

void cross_cell(OpticalRay ray, inout OpticalTraversal walk, float exit_distance) {
    // A corner contact has zero length and must not tint the ray.
    ivec3 crossed_axes = ivec3(lessThanEqual(walk.next_crossing, vec3(exit_distance)));
    walk.entry_normal = -vec3(crossed_axes * ray.step_direction);
    walk.cell += crossed_axes * ray.step_direction;
    walk.next_crossing += vec3(crossed_axes) * ray.crossing_stride;
    walk.entry_distance = exit_distance;
}

// Test one mask per brick. After rejecting a candidate, advance past
// its exit and resume at the next occupied cell along the same ray.
bool next_occupied_cell(OpticalRay ray, float reach, inout OpticalTraversal walk, out float exit_distance) {
    while (walk.entry_distance < reach && in_voxel_window(walk.cell)) {
        uvec2 mask = optical_boundaries[local_brick_index(walk.cell)];
        if ((mask.x | mask.y) == 0u) {
            leave_empty_brick(ray, walk);
            continue;
        }
        ivec3 brick = walk.cell >> brick_shift;
        do {
            exit_distance = min(walk.next_crossing.x, min(walk.next_crossing.y, walk.next_crossing.z));
            if (exit_distance > walk.entry_distance && brick_contains(mask, walk.cell))
                return true;
            if (exit_distance >= reach) return false;
            cross_cell(ray, walk, exit_distance);
        } while ((walk.cell >> brick_shift) == brick);
    }
    return false;
}
#endif
