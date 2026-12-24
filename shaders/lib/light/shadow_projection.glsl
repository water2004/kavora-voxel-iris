// The shadow caster and receiver must apply exactly the same warp.
// Compress the outer map so nearby terrain gets more shadow texels.
// The receiver also uses this scale to adapt its depth bias.
const float shadow_depth_scale = 0.35;
float shadow_warp_scale(vec2 clip_xy) {
    return 0.16 + 0.84 * length(clip_xy);
}

vec3 warp_shadow_position(vec3 clip_position, float warp_scale) {
    return vec3(clip_position.xy / warp_scale, clip_position.z * shadow_depth_scale);
}
