#include "/lib/water/medium.glsl"
#include "/lib/light/water_exit.glsl"

// Trace from the receiver in grid coordinates back to the water surface.
// The shadow atlas follows the straight air beam, so query it just above
// the interface in camera-relative coordinates using the air direction.
vec3 trace_sun_through_water(vec3 receiver_in_grid, vec3 to_light, vec3 to_surface, out WaterExit path) {
    path = trace_water_exit(receiver_in_grid, to_surface, length(vec3(voxel_extent)));
    if (path.distance < 0.0) return vec3(0.0);

    vec3 entry = receiver_in_grid - eye_in_grid() + to_surface * (path.distance + 0.012);
    vec3 air_transmission = solar_visibility(entry, to_light, path.sky_access);
    if (to_light.y > 0.04) air_transmission *= cloud_shadow(entry);
    vec3 water_transmission = water_beam_transmission(to_light, to_surface, path.distance, path.extinction);
    return path.tint * air_transmission * water_transmission;
}
