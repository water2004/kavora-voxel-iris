// The Iris submission volume also feeds voxel lighting. Scale only the
// optical projection when the player changes the shadow range.
#define KV_SHADOW_DISTANCE 112.0 // [64.0 80.0 96.0 112.0 128.0 144.0 160.0 192.0 256.0]
const float shadow_outer_radius = 2.0 * KV_SHADOW_DISTANCE;
const float shadow_uniform_share = 0.20;
const float shadow_center_span = 0.16 * KV_SHADOW_DISTANCE;

struct ShadowProjection {
    vec3 clip_position;
    float blocks_per_uv;     // Local area-equivalent width per UV unit.
    float blocks_per_depth;  // Distance along the light axis per [0, 1] depth unit.
};

// Both terms map the outer radius to the texture edge. Solve the center
// slope for the original near-field texel size, independently of reach.
ShadowProjection project_shadow(vec3 light_view, mat4 projection) {
    const float center_density = shadow_outer_radius / shadow_center_span;
    const float center_scale_inverse = (1.0 - shadow_uniform_share) / (center_density - shadow_uniform_share);
    vec2 light_plane = light_view.xy / shadow_outer_radius;
    // A smooth, rounded square uses the corners without a crease on either diagonal.
    vec2 squared_offset = light_plane * light_plane;
    float radius = sqrt(sqrt(dot(squared_offset, squared_offset)));
    float radial_warp = 1.0 / mix(center_scale_inverse, 1.0, radius);
    float tangential_density = mix(radial_warp, 1.0, shadow_uniform_share);

    // The derivative along a ray from the center differs from the scale
    // across it. Their product gives the area change of the projection.
    float radial_density = mix(center_scale_inverse * radial_warp * radial_warp, 1.0, shadow_uniform_share);
    float blocks_per_uv = 2.0 * shadow_outer_radius * inversesqrt(tangential_density * radial_density);

    // Iris uses an asymmetric depth interval. Keep the existing headroom
    // for tall casters, widening it when a long shadow range would clip.
    float depth_extent = shadow_outer_radius * abs(projection[2][2]);
    float depth_scale = min(0.35, 1.0 / (depth_extent + abs(projection[3][2])));
    float blocks_per_depth = 2.0 / (depth_scale * abs(projection[2][2]));
    float light_depth = projection[2][2] * light_view.z + projection[3][2];
    vec3 clip_position = vec3(light_plane * tangential_density, light_depth * depth_scale);
    return ShadowProjection(clip_position, blocks_per_uv, blocks_per_depth);
}
