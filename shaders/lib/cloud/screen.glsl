#include "/lib/core/scene_depth.glsl"
#include "/lib/cloud/state.glsl"
float cloud_limit(SceneHit endpoint) {
    return endpoint.found ? min(CLOUD_SKY - 32.0, length(endpoint.position)) : CLOUD_SKY;
}

// Water is the front endpoint. Glass is composed after its opaque background.
float cloud_ray_limit(vec2 screen_uv) {
    ivec2 size = ivec2(render_extent());
    ivec2 pixel = clamp(ivec2(screen_uv * size), ivec2(0), size - 1);
    float depth = front_depth(screen_uv);
    bool water = is_water_material(visible_interface(pixel, depth).material);
    if (water) return cloud_limit(front_hit(screen_uv, depth));
    return cloud_limit(opaque_hit(screen_uv));
}

vec2 cloud_jitter_pixels() {
    // Shift the ray lattice, not the world grid. Reconstruct uses the
    // same offset. No temporal dither if the player has disabled TAA.
    return temporal_sampling_enabled
               ? 0.84 * (fract(vec2(0.754877666, 0.569840291) * float(frameCounter & 63) + 0.5) - 0.5)
               : vec2(0.0);
}

float cloud_depth_weight(float scene_distance, vec2 cloud_depths) {
    // Separate disocclusions from changes behind the optically active
    // segment. A thin foreground object can never borrow a sky sample.
    float tolerance = 3.0 + 0.06 * min(scene_distance, cloud_depths.y);
    float depth_agreement =
        1.0 - smoothstep(0.35 * tolerance, 2.0 * tolerance, abs(scene_distance - cloud_depths.y));
    float cloud_in_front =
        cloud_depths.x > 0.0 ? smoothstep(1.08, 1.52, min(scene_distance, cloud_depths.y) / cloud_depths.x) : 0.0;
    return max(depth_agreement, cloud_in_front);
}
