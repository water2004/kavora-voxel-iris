#include "/lib/world/scene.glsl"
struct WaterExit {
    float distance;
    vec3 tint;
    vec3 extinction;
    float sky_access;
    bool blocked;
};

// The shadow mesh contains the surface of the water. Interior blocks have
// no faces, so search all three axes for the exit instead of testing air.
WaterExit trace_water_exit(vec3 ray_origin, vec3 ray_direction, float reach) {
    WaterExit result = WaterExit(-1.0, vec3(1.0), waterAttenuation(viewerClimate()), 0.0, false);
    ivec3 cell = ivec3(floor(ray_origin));
    ivec3 step_direction = ivec3(sign(ray_direction));
    vec3 inverse_direction = grid_inverse(ray_direction);
    vec3 boundary_distances = first_crossing(ray_origin, ray_direction, inverse_direction);
    float entry_distance = 0.0;
    while (in_voxel_window(cell)) {
        float exit_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
        uint record = geometry_at(cell);
        uint kind = exit_distance > entry_distance ? geometry_kind(record) : KV_AIR;
        if (kind == KV_SOLID) {
            result.blocked = true;
            return result;
        }
        if (kind == KV_WATER) {
            result.distance = exit_distance;
            result.extinction = voxel_water_extinction(record);
            result.sky_access = captured_sky_light(texelFetch(voxelBounds, cell, 0).r);
            return result;
        }
        if (kind == KV_GLASS)
            result.tint *= glass_transmission(record & geometry_payload, min(reach, exit_distance) - entry_distance);
        if (kind == KV_LEAVES) result.tint *= cell_transmission(record & geometry_payload);
        if (!(exit_distance < reach)) break;
        ivec3 crossed = ivec3(lessThanEqual(boundary_distances, vec3(exit_distance)));
        entry_distance = exit_distance;
        cell += step_direction * crossed;
        boundary_distances += vec3(crossed) * abs(inverse_direction);
    }
    return result;
}
