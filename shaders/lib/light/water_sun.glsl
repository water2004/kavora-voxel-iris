#include "/lib/water/medium.glsl"
#include "/lib/light/water_exit.glsl"

// The shadow atlas accumulates extinction along the straight air beam.
// Query it at the interface. Only the bent segment below it absorbs water.
vec3 waterSunlight(vec3 sample_position, vec3 light_direction, vec3 refracted_direction,
                   out WaterExit path) {
    path = trace_water_exit(sample_position, refracted_direction, length(vec3(voxel_extent)));
    if (path.distance < 0.0) return vec3(0.0);
    vec3 entry = sample_position - eye_in_grid() + refracted_direction * (path.distance + 0.012);
    vec3 transmission = solar_visibility(entry, light_direction, path.sky_access);
    if (light_direction.y > 0.04) transmission *= cloudShadow(entry);
    return path.tint * transmission * waterBeamThrough(light_direction, refracted_direction, path.distance, path.extinction);
}
