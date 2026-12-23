#include "/lib/light/daylight.glsl"
#include "/lib/sky/weather.glsl"

// Evaluates approximate sky, sunlight, and local voxel-lamp lighting at a forward-rendered vertex,
// matching the deferred lighting pass as closely as possible.
vec3 compute_forward_light(vec3 pos_relative_to_camera, vec2 block_and_sky_light, vec3 world_normal,
                           float sun_facing_cosine) {
    vec3 cell_pos = cellSpace(pos_relative_to_camera);
    ivec3 voxel_cell = ivec3(floor(cell_pos));
    vec3 dist_to_edge = min(cell_pos, vec3(extent) - cell_pos);
    float inside_volume_trust = smoothstep(0.0, 6.0, min(dist_to_edge.x, min(dist_to_edge.y, dist_to_edge.z)));

    float vanilla_block_light = 0.48 * block_and_sky_light.x * block_and_sky_light.x * block_and_sky_light.x;
    vec3 local_lamp_light = mix(vec3(vanilla_block_light), lampEstimate(voxel_cell), inside_volume_trust);
    vec3 total_light = ambientSky(world_normal, block_and_sky_light.y) + KV_LAMPS * local_lamp_light + vec3(0.0035);

    if (block_and_sky_light.y > 0.0 && sun_facing_cosine > 0.0) {
        float sky_factor = smoothstep(0.0, 0.64, block_and_sky_light.y);
        total_light += keyLight() * sun_facing_cosine * sky_factor
                       * shadowAt(pos_relative_to_camera, world_normal, 1) * cloudShadow(pos_relative_to_camera);
    }
    return total_light;
}
