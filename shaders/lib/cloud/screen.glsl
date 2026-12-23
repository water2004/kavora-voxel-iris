#include "/lib/core/scene_depth.glsl"
#include "/lib/cloud/state.glsl"
// Water is the front endpoint. Glass is composed after its opaque background.
float cloudEndpoint(vec2 screen_uv) {
    ivec2 size = ivec2(renderSize());
    ivec2 pixel = clamp(ivec2(screen_uv * size), ivec2(0), size - 1);
    float depth = front_depth(screen_uv);
    bool water = visible_interface(pixel, depth).material == MAT_WATER;
    SceneHit endpoint;
    if (water) endpoint = scene_hit(screen_uv, depth, true);
    else endpoint = opaque_hit(screen_uv);
    return endpoint.found ? min(CLOUD_SKY - 32.0, length(endpoint.position)) : CLOUD_SKY;
}

vec2 cloudOffset() {
    // Shift the ray lattice, not the world grid. Reconstruct uses the
    // same offset. No temporal dither if the player has disabled TAA.
    return temporal_sampling_enabled
               ? 0.84 * (fract(vec2(0.754877666, 0.569840291) * float(frameCounter & 63) + 0.5) - 0.5)
               : vec2(0.0);
}

float acceptEndpoint(float stop, vec2 meta) {
    // Separate disocclusions from changes behind the optically active
    // segment. A thin foreground object can never borrow a sky sample.
    float tol = 3.0 + 0.06 * min(stop, meta.y);
    float agree = 1.0 - smoothstep(0.35 * tol, 2.0 * tol, abs(stop - meta.y));
    float clear = meta.x > 0.0 ? smoothstep(1.08, 1.52, min(stop, meta.y) / meta.x) : 0.0;
    return max(agree, clear);
}
