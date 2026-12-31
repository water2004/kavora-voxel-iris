#include "/lib/world/scene.glsl"
#include "/lib/water/medium.glsl"

// A negative distance means no water surface was found. A solid blocker
// is conclusive, while an incomplete grid can still use a flat water column.
struct WaterExit {
    float distance; // Blocks along the ray to the far side of the water cell.
    vec3 tint;
    vec3 extinction;
    float sky_access;
    bool blocked;
};

// The same termination rule as an upward water exit: pass leaves,
// glass and partial models, stop at the first water surface or solid.
// The vertical path needs depth and lighting only, no directional tint.
WaterColumn water_above(vec3 receiver) {
    ivec3 cell = ivec3(floor(receiver));
    if (!in_voxel_window(cell)) return DRY;
    uvec2 surfaces = column_surfaces[surface_column_index(cell)];
    uint above = 0xffffffffu << (cell.y & 31);
    surfaces &= cell.y < 32 ? uvec2(above, 0xffffffffu) : uvec2(0u, above);
    if ((surfaces.x | surfaces.y) == 0u) return DRY;
    cell.y = surfaces.x == 0u ? 32 + findLSB(surfaces.y) : findLSB(surfaces.x);
    uint record = geometry_at(cell);
    if (geometry_kind(record) != KV_WATER) return DRY;
    float sky = captured_sky_light(texelFetch(voxelBounds, cell, 0).r);
    return WaterColumn(float(cell.y + 1) - receiver.y, voxel_water_extinction(record), sky);
}

// The shadow mesh contains the surface of the water. Interior blocks have
// no faces, so search all three axes for the exit instead of testing air.
WaterExit trace_water_exit(vec3 grid_origin, vec3 ray_direction, float reach) {
    WaterExit result = WaterExit(-1.0, vec3(1.0), biome_water_extinction(viewer_climate()), 0.0, false);
    ivec3 cell = ivec3(floor(grid_origin));
    ivec3 step_direction = ivec3(sign(ray_direction));
    vec3 inverse_direction = grid_inverse(ray_direction);
    vec3 boundary_distances = first_crossing(grid_origin, ray_direction, inverse_direction);
    float entry_distance = 0.0;
    while (in_voxel_window(cell)) {
        float exit_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
        uint geometry = geometry_at(cell);
        uint kind = exit_distance > entry_distance ? geometry_kind(geometry) : KV_AIR;
        if (kind == KV_SOLID) {
            result.blocked = true;
            return result;
        }
        ivec3 crossed = ivec3(lessThanEqual(boundary_distances, vec3(exit_distance)));
        // A shared side of two water cells is inside the same medium.
        if (kind == KV_WATER && (crossed.y != 0 || kind_at(cell + crossed * step_direction) != KV_WATER)) {
            result.distance = exit_distance;
            result.extinction = voxel_water_extinction(geometry);
            result.sky_access = captured_sky_light(texelFetch(voxelBounds, cell, 0).r);
            return result;
        }
        if (kind == KV_GLASS) {
            float glass_distance = min(reach, exit_distance) - entry_distance;
            result.tint *= glass_transmission(geometry & geometry_payload, glass_distance);
        }
        if (kind == KV_LEAVES) result.tint *= cell_transmission(geometry & geometry_payload);
        if (!(exit_distance < reach)) break;
        entry_distance = exit_distance;
        cell += step_direction * crossed;
        boundary_distances += vec3(crossed) * abs(inverse_direction);
    }
    return result;
}
