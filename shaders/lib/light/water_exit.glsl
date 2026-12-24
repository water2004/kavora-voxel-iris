#include "/lib/world/scene.glsl"
// The shadow mesh contains the surface of the water. Interior blocks have
// no faces, so search all three axes for the exit instead of testing air.
float beamLength(vec3 ray_origin, vec3 ray_direction, float reach, out vec3 tint) {
    tint = vec3(1.0);
    ivec3 cell = ivec3(floor(ray_origin)), stepDir = ivec3(sign(ray_direction));
    vec3 cell_stride = 1.0 / max(abs(ray_direction), vec3(0.000001));
    vec3 boundary_distances =
        mix(fract(ray_origin), 1.0 - fract(ray_origin), greaterThanEqual(ray_direction, vec3(0.0))) * cell_stride;
    while (worldContains(cell)) {
        float exit_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
        uint record = geometry_at(cell);
        uint kind = geometry_kind(record);
        if (kind == KV_SOLID) return -1.0;
        if (kind == KV_WATER) return exit_distance;
        if (kind == KV_LEAVES || kind == KV_GLASS) tint *= transmission(record & geometry_payload);
        if (exit_distance >= reach) break;
        ivec3 crossed = ivec3(lessThanEqual(boundary_distances, vec3(exit_distance)));
        cell += stepDir * crossed;
        boundary_distances += vec3(crossed) * cell_stride;
    }
    return -1.0;
}
