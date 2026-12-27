#include "/lib/light/shadow_projection.glsl"
// Terrain and actors write the same warped shadow projection. The two
// depths distinguish a tinted transparent blocker from an opaque one.
uniform sampler2D shadowtex0, shadowtex1, shadowcolor0;
uniform mat4 shadowModelView, shadowProjection;
// A gather returns the lower-left texel in w. Reuse all four depths
// for the blocker distance so a gap between leaves stays a gap.
float shadow_bilinear(vec4 taps, vec2 fraction) {
    return mix(mix(taps.w, taps.z, fraction.x), mix(taps.x, taps.y, fraction.x), fraction.y);
}

vec4 canopy_transfer(vec4 separation_blocks) {
    // A sheet of leaves transmits much more than an entire crown.
    return 1.0 / (1.0 + 0.46 * separation_blocks * separation_blocks);
}

SunShadow sample_sun_shadow(vec3 camera_relative_position, vec3 face_normal, int sample_count) {
    // The shadow camera snaps to a grid. Measure coverage from the actual
    // camera in the light plane, before snapping and radial compression.
    vec3 light_offset = mat3(shadowModelView) * camera_relative_position;
    float plane_scale = abs(shadowProjection[0][0]);
    float radius = length(light_offset.xy) * plane_scale / shadow_outer_radius;
    if (radius >= 1.0) return SunShadow(vec3(1.0), 0.0, 0.0);

    vec3 light_view = light_offset + shadowModelView[3].xyz + mat3(shadowModelView) * (face_normal * 0.028);
    ShadowProjection projected = project_shadow(vec4(light_view, 1.0), shadowProjection);
    float coverage = 1.0 - smoothstep(0.8, 1.0, radius);
    coverage *= 1.0 - smoothstep(0.95, 1.0, abs(projected.clip_position.z));

    // Reserve a texel for the four-depth gather at the edge of either disc.
    float texel_size = 1.0 / float(textureSize(shadowtex1, 0).x);
    vec2 edge_distance = 0.5 * (1.0 - abs(projected.clip_position.xy));
    float filter_room = min(edge_distance.x, edge_distance.y) - texel_size;
    coverage *= smoothstep(0.0, texel_size, filter_room);
    if (coverage <= 0.0) return SunShadow(vec3(1.0), 0.0, 0.0);

    vec3 shadow_position = projected.clip_position * 0.5 + 0.5;
    float blocks_per_depth = projected.blocks_per_depth;
    float pixel_span = 2.0 * projected.texel_scale * texel_size / plane_scale;
    shadow_position.z -= (0.012 + 1.1 * pixel_span) / blocks_per_depth;
    if (sample_count <= 1) {
        float all_depth = textureLod(shadowtex0, shadow_position.xy, 0.0).r;
        if (shadow_position.z <= all_depth) return SunShadow(vec3(1.0), 0.0, coverage);
        float opaque_depth = textureLod(shadowtex1, shadow_position.xy, 0.0).r;
        vec4 blocker = textureLod(shadowcolor0, shadow_position.xy, 0.0);
        if (shadow_position.z <= opaque_depth) return SunShadow(blocker.rgb, 0.0, coverage);
        float separation = (shadow_position.z - opaque_depth) * blocks_per_depth;
        return SunShadow(vec3(0.0), (1.0 - blocker.a) * canopy_transfer(vec4(separation)).x, coverage);
    }
    float rotation_seed = hash12(shadow_position.xy / texel_size + jitter(frameCounter) * 31.71);
    float rotation_angle = rotation_seed * 6.2831853;
    float search_radius = min(filter_room, texel_size * clamp(3.2 / projected.texel_scale, 2.2, 6.0));
    float blocker_depth_sum = 0.0;
    int blocker_count = 0;
    for (int sample_index = 0; sample_index < 4; sample_index++) {
        float angle = rotation_angle + float(sample_index) * 2.399963;
        vec2 sample_uv = shadow_position.xy
                         + vec2(cos(angle), sin(angle)) * sqrt((float(sample_index) + 0.5) * 0.25) * search_radius;
        float sample_depth = textureLod(shadowtex1, sample_uv, 0.0).r;
        if (sample_depth < shadow_position.z) {
            blocker_depth_sum += sample_depth;
            blocker_count++;
        }
    }
    float blocker_separation =
        blocker_count > 0 ? max(0.0, shadow_position.z - blocker_depth_sum / float(blocker_count)) : 0.0;
    // Sample the core of the projected solar disc. The outer edge
    // contributes less, and bilinear PCF already covers one footprint.
    float penumbra = blocker_separation * blocks_per_depth * (0.45 * SUN_RADIUS);
    float filter_radius = min(filter_room, texel_size * (0.68 + min(5.5, penumbra / pixel_span)) * KV_SHADOW_SOFTNESS);
    vec3 transmission_sum = vec3(0.0);
    float canopy_sum = 0.0;
    for (int sample_index = 0; sample_index < sample_count; sample_index++) {
        float angle = rotation_angle + float(sample_index) * 2.399963;
        vec2 sample_uv = shadow_position.xy
                         + vec2(cos(angle), sin(angle)) * sqrt((float(sample_index) + 0.5) / float(sample_count))
                               * filter_radius;
        vec2 texel_position = sample_uv / texel_size - 0.5;
        vec2 gather_uv = (floor(texel_position) + 1.0) * texel_size;
        vec2 fraction = fract(texel_position);
        vec4 all_depths = textureGather(shadowtex0, gather_uv, 0);
        vec4 receiver = vec4(shadow_position.z);
        float all_visible = shadow_bilinear(vec4(greaterThanEqual(all_depths, receiver)), fraction);
        transmission_sum += all_visible;
        if (all_visible >= 0.999) continue;

        vec4 depths = textureGather(shadowtex1, gather_uv, 0);
        float opaque_visible = shadow_bilinear(vec4(greaterThanEqual(depths, receiver)), fraction);
        if (opaque_visible > all_visible) {
            vec3 tint = textureLod(shadowcolor0, sample_uv, 0.0).rgb;
            transmission_sum += (opaque_visible - all_visible) * tint;
        }
        // Match each canopy tag to its own blocker before interpolation.
        // One close leaf in front of a wall must not transmit the wall.
        vec4 foliage = 1.0 - textureGather(shadowcolor0, gather_uv, 3);
        vec4 separation = (receiver - depths) * blocks_per_depth;
        vec4 weight = foliage * vec4(lessThan(depths, receiver)) * canopy_transfer(separation);
        canopy_sum += shadow_bilinear(weight, fraction);
    }
    return SunShadow(transmission_sum / float(sample_count), canopy_sum / float(sample_count), coverage);
}
