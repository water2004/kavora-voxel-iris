#include "/lib/light/shadow_projection.glsl"
// Terrain and actors write the same warped shadow projection. The two
// depths distinguish a tinted transparent blocker from an opaque one.
uniform sampler2D shadowtex0, shadowtex1, shadowcolor0;
uniform mat4 shadowModelView, shadowProjection;
float shadowBilinear(sampler2D depth_map, vec2 sample_uv, float receiver_depth, float texel_size) {
    vec2 texel_position = sample_uv / texel_size - 0.5;
    vec2 fraction = fract(texel_position);
    vec4 sample_depth = textureGather(depth_map, (floor(texel_position) + 1.0) * texel_size, 0);
    vec4 visible = vec4(greaterThanEqual(sample_depth, vec4(receiver_depth)));
    return mix(mix(visible.w, visible.z, fraction.x), mix(visible.x, visible.y, fraction.x), fraction.y);
}

vec3 shadowAt(vec3 camera_relative_position, vec3 face_normal, int sample_count) {
    vec3 shadow_position =
        (shadowProjection * shadowModelView * vec4(camera_relative_position + face_normal * 0.028, 1.0)).xyz;
    float warp_scale = shadow_warp_scale(shadow_position.xy);
    shadow_position = warp_shadow_position(shadow_position, warp_scale);
    float edge_fade = smoothstep(0.89, 0.995, max(abs(shadow_position.x), abs(shadow_position.y)));
    if (edge_fade >= 1.0 || abs(shadow_position.z) >= 1.0) return vec3(1.0);
    shadow_position = shadow_position * 0.5 + 0.5;
    shadow_position.z -= 0.000055 + 0.000165 * warp_scale;
    if (sample_count <= 1) {
        float all_visible = textureLod(shadowtex0, shadow_position.xy, 0.0).r;
        vec3 transmission = shadow_position.z <= all_visible
                                ? vec3(1.0)
                                : (shadow_position.z <= textureLod(shadowtex1, shadow_position.xy, 0.0).r
                                       ? textureLod(shadowcolor0, shadow_position.xy, 0.0).rgb
                                       : vec3(0.0));
        return mix(transmission, vec3(1.0), edge_fade);
    }
    float texel_size = 1.0 / float(textureSize(shadowtex1, 0).x);
    float jitter = hash12(shadow_position.xy * 4096.0 + float(frameCounter & 63) * vec2(17.13, 31.71));
    float rotation_angle = jitter * 6.2831853;
    float search_radius = texel_size * clamp(3.2 / max(warp_scale, 0.35), 2.2, 6.0);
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
    float filter_radius = texel_size * (0.95 + clamp(blocker_separation * 175.0, 0.0, 5.5)) * KV_SHADOW_SOFTNESS;
    vec3 transmission_sum = vec3(0.0);
    for (int sample_index = 0; sample_index < sample_count; sample_index++) {
        float angle = rotation_angle + float(sample_index) * 2.399963;
        vec2 sample_uv = shadow_position.xy
                         + vec2(cos(angle), sin(angle)) * sqrt((float(sample_index) + 0.5) / float(sample_count))
                               * filter_radius;
        float all_visible = shadowBilinear(shadowtex0, sample_uv, shadow_position.z, texel_size);
        if (all_visible >= 0.999)
            transmission_sum += 1.0;
        else {
            float opaque_visible = shadowBilinear(shadowtex1, sample_uv, shadow_position.z, texel_size);
            transmission_sum +=
                all_visible + max(0.0, opaque_visible - all_visible) * textureLod(shadowcolor0, sample_uv, 0.0).rgb;
        }
    }
    return mix(transmission_sum / float(sample_count), vec3(1.0), edge_fade);
}
