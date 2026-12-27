// Iris scales one shadowDistance to one unit in the unwarped light plane.
// Keep a second ring for distant casters in the same map. Reserve one
// fifth of its width for uniform sampling so the outer texels stay useful.
const float shadow_outer_radius = 2.0;
const float shadow_uniform_share = 0.20;
const float shadow_center_texel_scale = 0.16;

struct ShadowProjection {
    vec3 clip_position;
    float texel_scale;
    float blocks_per_depth;
};

// Both terms map the outer radius to the texture edge. Solve the center
// slope for the original near-field texel size, independently of reach.
ShadowProjection project_shadow(vec4 light_view, mat4 projection) {
    vec3 light_clip = (projection * light_view).xyz;
    const float center_density = shadow_outer_radius / shadow_center_texel_scale;
    const float core = (1.0 - shadow_uniform_share) / (center_density - shadow_uniform_share);
    vec2 offset = light_clip.xy / shadow_outer_radius;
    // A smooth, rounded square uses the corners without a crease on either diagonal.
    vec2 squared = offset * offset;
    float radius = sqrt(sqrt(dot(squared, squared)));
    float focus = 1.0 / mix(core, 1.0, radius);
    float scale = mix(focus, 1.0, shadow_uniform_share);

    // The derivative along a ray from the center differs from the scale
    // across it. Their product gives the area change of the projection.
    float radial_density = mix(core * focus * focus, 1.0, shadow_uniform_share);
    float texel_scale = shadow_outer_radius * inversesqrt(scale * radial_density);

    // Iris uses an asymmetric depth interval. Keep the existing headroom
    // for tall casters, widening it when a long shadow range would clip.
    float depth_extent = shadow_outer_radius * abs(projection[2][2] / projection[0][0]);
    float depth_scale = min(0.35, 1.0 / (depth_extent + abs(projection[3][2])));
    float blocks_per_depth = 2.0 / (depth_scale * abs(projection[2][2]));
    vec3 position = vec3(offset * scale, light_clip.z * depth_scale);
    return ShadowProjection(position, texel_scale, blocks_per_depth);
}
