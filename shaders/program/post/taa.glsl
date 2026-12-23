bool brick_was_edited(ivec3 cell_position) {
    return worldContains(cell_position) && changes[brickIndex(cell_position)] != 0u;
}

#include "/lib/temporal/history_filter.glsl"

// The current frame gives us both a colour range for history clipping and
// a filtered fallback when the previous frame cannot be used.
struct PixelNeighborhood {
    vec3 min_color;
    vec3 max_color;
    vec3 filtered_color;
    bool only_sky;
    bool only_water;
};

PixelNeighborhood sample_neighborhood(ivec2 pixel, ivec2 render_size, vec3 center_color, Reprojection motion) {
    vec3 min_color = center_color, max_color = min_color;
    bool only_sky = motion.sky;
    bool only_water = motion.liquid;
    vec3 weighted_color = vec3(0.0);
    float total_weight = 0.0;
    for (int offset_x = -1; offset_x <= 1; offset_x++)
        for (int offset_y = -1; offset_y <= 1; offset_y++) {
            vec4 neighbor =
                texelFetch(colortex7, clamp(pixel + ivec2(offset_x, offset_y), ivec2(0), render_size - 1), 0);
            vec3 neighbor_color = neighbor.rgb;
            only_sky = only_sky && is_sky_tag(neighbor.w);
            only_water = only_water && is_water_tag(neighbor.w);
            min_color = min(min_color, neighbor_color);
            max_color = max(max_color, neighbor_color);
            vec2 sample_offset = vec2(offset_x, offset_y) + jitter(frameCounter);
            float sample_weight =
                exp2(-4.5 * dot(sample_offset, sample_offset)) / (1.0 + 0.5 * luminance(neighbor_color));
            weighted_color += sample_weight * neighbor_color;
            total_weight += sample_weight;
        }
    return PixelNeighborhood(min_color, max_color, weighted_color / total_weight, only_sky, only_water);
}

// A moving translucent foreground can unveil detail much faster
// than the motion of the background. Read coverage at the prior
// position of the background. Require some camera translation
// before treating a change in cloud coverage as parallax.
float adjust_cloud_history(vec2 current_uv, Reprojection motion, PixelNeighborhood neighborhood,
                           bool can_recover_background, float camera_travel, float motion_weight,
                           inout vec3 previous_color) {
    float cloud_reveal = smoothstep(0.018, 0.24, camera_travel);
    if (cloud_reveal <= 0.0) return 1.0;
    float motion_pixels = length(motion.pixels);
    vec4 previous_cloud = textureLod(colortex11, motion.historyUV, 0.0);
    vec4 cloud = textureLod(colortex9, current_uv, 0.0);
    float opacity_change = abs(previous_cloud.a - cloud.a);
    float previous_luminance = luminance(previous_cloud.rgb);
    float current_luminance = luminance(cloud.rgb);
    float cloud_change = max(opacity_change, 0.31 * abs(previous_luminance - current_luminance)
                                                 / (0.045 + previous_luminance + current_luminance));
    float cloud_response = cloud_reveal * smoothstep(0.018, 0.14, cloud_change);
    float cloud_reuse = 0.0;
    if (cloud_response > 0.0 && can_recover_background) {
        // The old pixel already contains its cloud foreground. Preserve
        // the terrain AA by transferring only its observable remainder.
        float previous_transmittance = 1.0 - previous_cloud.a;
        float current_transmittance = 1.0 - cloud.a;
        float transmittance_ratio = current_transmittance / max(previous_transmittance, 0.04);
        vec3 adjusted_history =
            cloud.rgb + transmittance_ratio * max(vec3(0.0), previous_color - previous_cloud.rgb);
        float cloud_confidence =
            smoothstep(0.09, 0.38, previous_transmittance) * (1.0 - smoothstep(1.28, 2.20, transmittance_ratio));
        float cloud_parallax = motion_weight * (1.0 - smoothstep(0.25, 1.0, motion_pixels));
        cloud_reuse = 0.88 * cloud_confidence * (1.0 - 0.15 * cloud_parallax);
        previous_color =
            mix(previous_color, clamp(adjusted_history, neighborhood.min_color, neighborhood.max_color),
                cloud_response * cloud_confidence);
    }
    return 1.0 - cloud_response * (1.0 - cloud_reuse);
}

vec3 accumulate_color(ivec2 pixel, vec4 current_sample, Reprojection motion, float coverage) {
    ivec2 render_size = textureSize(colortex7, 0);
    vec2 previous_uv = motion.historyUV;
    float motion_pixels = length(motion.pixels);
    float camera_travel = length(cameraPosition - previousCameraPosition);
    // Camera metres alone cannot measure the footprint of a distant rod.
    // Translation only matters through projected velocity and parallax.
    float motion_weight = smoothstep(0.035, 0.82, motion_pixels);
    PixelNeighborhood neighborhood = sample_neighborhood(pixel, render_size, current_sample.rgb, motion);
    // End sky pixels are integrated at the display centre. Reusing
    // a static direction would drag the planet and its moving rings.
    // Retain ordinary subpixel coverage along real raster silhouettes.
    if (is_end && neighborhood.only_sky && coverage == 0.0) {
        return current_sample.rgb;
    }
    vec3 color = mix(current_sample.rgb, neighborhood.filtered_color, 0.93 * motion_weight);

    // A camera cut or a newly visible pixel has no usable previous sample.
    bool inside_screen = all(lessThan(abs(previous_uv - 0.5), vec2(0.5)));
    if (frameCounter <= 1 || camera_travel >= 12.0 || !motion.inFront || !inside_screen) return color;

    vec3 previous_color = motion_weight > 0.01 ? sample_cubic_history(colortex10, previous_uv)
                                               : textureLod(colortex10, previous_uv, 0.0).rgb;
    // A rotation produces the same flow at different depths. A depth
    // discontinuity invalidates history only when parallax separates it.
    if (any(isnan(previous_color)) || any(isinf(previous_color))) previous_color = current_sample.rgb;
    float expected_distance = motion.sky ? 1e4 : max(length(motion.previous), 0.1);
    // Classify the nearest sample. Filtering signed depth tags would
    // otherwise mix moving entities with static surfaces or the sky.
    float history_tag = nearest_history(colortex10, previous_uv).a;
    bool previous_actor = history_tag < FORWARD_HISTORY;
    bool previous_sky = history_tag < 0.0 && !previous_actor;
    float previous_distance = previous_actor ? max(0.1, ACTOR_HISTORY - history_tag)
                              : previous_sky ? 1e4
                                             : max(history_tag, 0.1);
    float distance_error =
        motion.sky != previous_sky ? 1.0 : abs(previous_distance - expected_distance) / expected_distance;
    float focal_length_pixels = 0.5 * float(render_size.y) / length(gbufferProjectionInverse[1].xyz);
    float parallax_pixels =
        camera_travel * abs(1.0 / expected_distance - 1.0 / previous_distance) * focal_length_pixels;
    float disocclusion = smoothstep(0.02, 0.09, distance_error) * smoothstep(0.05, 0.90, parallax_pixels);
    float history_weight = 1.0 - disocclusion;
    // Test the old receiver as well, so breaking a block immediately
    // uncovers its background. Adjacent pages retain strict clipping
    // on the edit frame for changes in indirect and cast light.
    bool near_edit = false;
    if (!motion.sky) {
        ivec3 current_cell = ivec3(floor(eyePoint() + motion.position));
        ivec3 previous_cell = ivec3(floor(eyePoint() + normalize(motion.position) * previous_distance));
        near_edit = brick_was_edited(current_cell) || (!previous_sky && brick_was_edited(previous_cell));
        if (near_edit && distance_error > 0.025) history_weight = 0.0;
    }
    // A hand source can light a stationary wall while the view turns.
    // Use the current neighbourhood to bound this radiance change.
    float moving_light_influence =
        has_moving_lights() && !motion.sky ? 1.0 - smoothstep(2.0, 14.0, expected_distance) : 0.0;
    history_weight *= 1.0 - 0.35 * moving_light_influence;
    if (motion.actor != previous_actor)
        history_weight = 0.0;
    else if (motion.actor)
        history_weight *= (motion.tracked ? 0.94 : 0.24) * (1.0 - smoothstep(0.025, 0.12, distance_error));

    if (render_clouds && isEyeInWater != 1 && !motion.actor && !previous_actor && coverage == 0.0) {
        bool can_recover_background = !motion.liquid && current_sample.w != GLASS_TAG
                                      && (!motion.sky || neighborhood.only_sky) && previous_sky == motion.sky;
        history_weight *= adjust_cloud_history(uv, motion, neighborhood, can_recover_background, camera_travel,
                                               motion_weight, previous_color);
    }

    // Parallel subpixel edges can vanish from the entire 3x3 footprint
    // at one jitter phase. The current range is not a bound on integrated
    // coverage. A stationary optical path can also integrate coverage
    // inside a water surface. Keep the hard clip at its outline.
    vec3 clipped_history = clamp(previous_color, neighborhood.min_color, neighborhood.max_color);
    bool stable_geometry =
        !motion.actor && !previous_actor && !motion.liquid && (!neighborhood.only_sky || !previous_sky);
    if (near_edit) stable_geometry = false;
    float unclipped_weight = stable_geometry ? (1.0 - disocclusion) / (1.0 + 0.5 * motion_pixels) : 0.0;
    if (motion.pom > 0.0 && camera_travel > 1e-4) {
        float parallax_slip = smoothstep(0.0005, 0.015, camera_travel)
                              * smoothstep(0.012, 0.06, abs(previous_distance - expected_distance));
        unclipped_weight *= 1.0 - parallax_slip;
        history_weight *= 1.0 - 0.45 * parallax_slip;
    }
    float stable_water =
        neighborhood.only_water && !near_edit && !previous_actor && !previous_sky
            ? (1.0 - motion_weight) * motion.optical * (1.0 - smoothstep(0.005, 0.025, distance_error))
            : 0.0;
    unclipped_weight = max(unclipped_weight, stable_water);
    unclipped_weight *= 1.0 - moving_light_influence;
    clipped_history = mix(clipped_history, previous_color, unclipped_weight);
    float contrast =
        abs(luminance(clipped_history - color)) / (0.06 + luminance(color) + luminance(clipped_history));
    history_weight *= mix(0.926, mix(0.85, 0.68, smoothstep(1.0, 28.0, motion_pixels)), motion_weight);
    history_weight /= 1.0 + 0.86 * motion_weight * contrast * (1.0 - unclipped_weight);
    // The cloud pass already accumulates subpixel history. Do not
    // accumulate it twice at full strength. Keep silhouette AA.
    if (neighborhood.only_sky && current_sample.a < SKY_TAG) history_weight *= 0.65;
    if (motion.liquid) {
        float water_shift_pixels = camera_travel * float(render_size.y) / expected_distance;
        float water_retention =
            mix(0.70, mix(0.63, 0.24, smoothstep(5.0, 16.0, water_shift_pixels)), motion_weight);
        history_weight *= motion.optical * mix(water_retention, 1.0, stable_water);
    }
    if (history_tag == FORWARD_HISTORY || coverage > 0.0) {
        // Previous layer depth may belong to the background. Only reuse
        // locally supported colors, never a trail over a newly clear pixel.
        clipped_history = clamp(previous_color, neighborhood.min_color, neighborhood.max_color);
        history_weight *= history_tag == FORWARD_HISTORY && coverage > 0.0 ? 1.0 - coverage : 0.0;
    }
    color = mix(color, clipped_history, history_weight * KV_TAA_HISTORY);
    return color;
}
