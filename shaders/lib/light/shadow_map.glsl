#include "/lib/light/shadow_projection.glsl"

// Terrain and actors write the same warped shadow projection. The two
// depths distinguish a tinted transparent blocker from an opaque one.
uniform sampler2D shadowtex0, shadowtex1, shadowcolor0;
uniform mat4 shadowModelView, shadowProjection;

// A gather returns the lower-left texel in w. Interpolate visibility
// after each depth comparison so a gap between leaves stays a gap.
float shadow_bilinear(vec4 taps, vec2 fraction) {
    return mix(mix(taps.w, taps.z, fraction.x), mix(taps.x, taps.y, fraction.x), fraction.y);
}

vec4 canopy_transfer(vec4 separation_blocks) {
    // A sheet of leaves transmits much more than an entire crown.
    return 1.0 / (1.0 + 0.46 * separation_blocks * separation_blocks);
}

// Secondary hits and volumetric queries need only the center sample.
// Compare both layers before interpreting a colored surface as foliage.
SunShadow point_sun_shadow(vec3 shadow_position, float blocks_per_depth, float coverage, float texel_span) {
    float front_layer_depth = textureLod(shadowtex0, shadow_position.xy, 0.0).r;
    if (shadow_position.z <= front_layer_depth) return SunShadow(vec3(1.0), 0.0, coverage, texel_span);
    float opaque_depth = textureLod(shadowtex1, shadow_position.xy, 0.0).r;
    vec4 blocker = textureLod(shadowcolor0, shadow_position.xy, 0.0);
    if (shadow_position.z <= opaque_depth) return SunShadow(blocker.rgb, 0.0, coverage, texel_span);
    float depth_gap_blocks = (shadow_position.z - opaque_depth) * blocks_per_depth;
    return SunShadow(vec3(0.0), (1.0 - blocker.a) * canopy_transfer(vec4(depth_gap_blocks)).x, coverage, texel_span);
}

// Both the blocker search and the final filter use the same rotated disk.
// The square root gives each sample an equal area, including the center.
vec2 shadow_disc_offset(int sample_index, int sample_count, float rotation_angle) {
    const float golden_angle = 2.399963;
    float angle = rotation_angle + float(sample_index) * golden_angle;
    float radius = sqrt((float(sample_index) + 0.5) / float(sample_count));
    return vec2(cos(angle), sin(angle)) * radius;
}

// Only opaque blockers determine the penumbra width. Glass contributes
// its tint later when filtering the two layers together.
float blocker_distance_blocks(vec3 shadow_position, float search_radius, float rotation_angle,
                              float blocks_per_depth) {
    const int blocker_samples = 4;
    float blocker_depth_sum = 0.0;
    int blocker_count = 0;
    for (int sample_index = 0; sample_index < blocker_samples; sample_index++) {
        vec2 offset = shadow_disc_offset(sample_index, blocker_samples, rotation_angle);
        vec2 sample_uv = shadow_position.xy + offset * search_radius;
        float sample_depth = textureLod(shadowtex1, sample_uv, 0.0).r;
        if (sample_depth < shadow_position.z) {
            blocker_depth_sum += sample_depth;
            blocker_count++;
        }
    }
    if (blocker_count == 0) return 0.0;
    float mean_depth = blocker_depth_sum / float(blocker_count);
    return max(0.0, shadow_position.z - mean_depth) * blocks_per_depth;
}

SunShadow sample_sun_shadow(vec3 camera_relative_position, vec3 face_normal, int sample_count) {
    // The shadow camera snaps to a grid. Measure coverage from the actual
    // camera in the light plane, before snapping and radial compression.
    vec3 light_offset = mat3(shadowModelView) * camera_relative_position;
    float radius = length(light_offset.xy) / shadow_outer_radius;
    if (radius >= 1.0) return SunShadow(vec3(1.0), 0.0, 0.0, 0.0);

    vec3 light_view = light_offset + shadowModelView[3].xyz + mat3(shadowModelView) * (face_normal * 0.028);
    ShadowProjection projected = project_shadow(light_view, shadowProjection);
    float coverage = 1.0 - smoothstep(0.8, 1.0, radius);
    coverage *= 1.0 - smoothstep(0.95, 1.0, abs(projected.clip_position.z));

    // Reserve a texel for the four-depth gather at the edge of either disc.
    float texel_uv = 1.0 / float(textureSize(shadowtex1, 0).x);
    vec2 edge_distance = 0.5 * (1.0 - abs(projected.clip_position.xy));
    float available_uv_radius = min(edge_distance.x, edge_distance.y) - texel_uv;
    coverage *= smoothstep(0.0, texel_uv, available_uv_radius);
    if (coverage <= 0.0) return SunShadow(vec3(1.0), 0.0, 0.0, 0.0);

    vec3 shadow_position = projected.clip_position * 0.5 + 0.5;
    float blocks_per_depth = projected.blocks_per_depth;
    float blocks_per_texel = projected.blocks_per_uv * texel_uv;
    shadow_position.z -= (0.012 + 1.1 * blocks_per_texel) / blocks_per_depth;
    if (sample_count <= 1) return point_sun_shadow(shadow_position, blocks_per_depth, coverage, blocks_per_texel);

    float rotation_seed = hash12(shadow_position.xy / texel_uv + current_jitter_pixels() * 31.71);
    float rotation_angle = rotation_seed * 6.2831853;
    float search_texels = clamp(3.2 * shadow_outer_radius / projected.blocks_per_uv, 2.2, 6.0);
    float search_radius = min(available_uv_radius, texel_uv * search_texels);
    float separation_blocks = blocker_distance_blocks(shadow_position, search_radius, rotation_angle, blocks_per_depth);
    // The outer solar disc contributes less. Bilinear filtering already
    // covers one texel even when the receiver touches the blocker.
    float penumbra_blocks = separation_blocks * penumbra_slope;
    float filter_texels = 0.68 + min(5.5, penumbra_blocks / blocks_per_texel);
    float filter_radius = min(available_uv_radius, texel_uv * filter_texels * KV_SHADOW_SOFTNESS);

    vec3 transmission_sum = vec3(0.0);
    float canopy_sum = 0.0;
    for (int sample_index = 0; sample_index < sample_count; sample_index++) {
        vec2 offset = shadow_disc_offset(sample_index, sample_count, rotation_angle);
        vec2 sample_uv = shadow_position.xy + offset * filter_radius;
        vec2 texel_position = sample_uv / texel_uv - 0.5;
        vec2 gather_uv = (floor(texel_position) + 1.0) * texel_uv;
        vec2 fraction = fract(texel_position);
        vec4 front_depths = textureGather(shadowtex0, gather_uv, 0);
        vec4 receiver_depth = vec4(shadow_position.z);
        float unobstructed = shadow_bilinear(vec4(greaterThanEqual(front_depths, receiver_depth)), fraction);
        transmission_sum += unobstructed;
        if (unobstructed >= 0.999) continue;

        vec4 opaque_depths = textureGather(shadowtex1, gather_uv, 0);
        float opaque_visibility = shadow_bilinear(vec4(greaterThanEqual(opaque_depths, receiver_depth)), fraction);
        if (opaque_visibility > unobstructed) {
            vec3 tint = textureLod(shadowcolor0, sample_uv, 0.0).rgb;
            transmission_sum += (opaque_visibility - unobstructed) * tint;
        }
        // Match each canopy tag to its own blocker before interpolation.
        // One close leaf in front of a wall must not transmit the wall.
        vec4 foliage = 1.0 - textureGather(shadowcolor0, gather_uv, 3);
        vec4 depth_gap_blocks = (receiver_depth - opaque_depths) * blocks_per_depth;
        vec4 leaf_transfer = foliage * vec4(lessThan(opaque_depths, receiver_depth)) * canopy_transfer(depth_gap_blocks);
        canopy_sum += shadow_bilinear(leaf_transfer, fraction);
    }
    return SunShadow(transmission_sum / float(sample_count), canopy_sum / float(sample_count), coverage, blocks_per_texel);
}
