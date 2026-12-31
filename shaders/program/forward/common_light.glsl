#include "/lib/light/field.glsl"
#include "/lib/light/daylight.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/sky/lightning.glsl"

// Evaluates approximate sky, sunlight, and local voxel-lamp lighting at a forward-rendered vertex,
// matching the deferred lighting pass as closely as possible.
vec3 compute_forward_light(vec3 pos_relative_to_camera, vec2 block_and_sky_light, vec3 world_normal,
                           float sun_facing_cosine) {
    vec3 cell_pos = camera_to_grid(pos_relative_to_camera);
    ivec3 voxel_cell = ivec3(floor(cell_pos));
    vec3 dist_to_edge = min(cell_pos, vec3(voxel_extent) - cell_pos);
    float inside_volume_trust = smoothstep(0.0, 6.0, min(dist_to_edge.x, min(dist_to_edge.y, dist_to_edge.z)));

    float vanilla_block_light = 0.48 * block_and_sky_light.x * block_and_sky_light.x * block_and_sky_light.x;
    vec3 local_lamp_light = mix(vec3(vanilla_block_light), mean_lamp_radiance(voxel_cell), inside_volume_trust);
    vec3 total_light = ambient_sky(world_normal, block_and_sky_light.y) + KV_LAMPS * local_lamp_light + vec3(0.0035);

    if (sun_facing_cosine > 0.0) {
        vec3 visibility = solar_visibility(pos_relative_to_camera, world_normal, block_and_sky_light.y);
        total_light += surface_beam() * sun_facing_cosine * visibility * cloud_shadow(pos_relative_to_camera);
    }
    if (flash_active()) {
        vec3 direction;
        vec3 light = storm_irradiance(pos_relative_to_camera, block_and_sky_light.y, direction);
        total_light += light * (0.3 + 0.7 * saturate(dot(world_normal, direction)));
    }
    return total_light;
}
