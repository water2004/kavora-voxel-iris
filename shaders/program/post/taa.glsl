#include "/lib/temporal/history_filter.glsl"
#include "/lib/light/history.glsl"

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
            vec2 sample_offset = vec2(offset_x, offset_y) - current_jitter_pixels();
            float sample_weight =
                exp2(-4.5 * dot(sample_offset, sample_offset)) / (1.0 + 0.5 * luminance(neighbor_color));
            weighted_color += sample_weight * neighbor_color;
            total_weight += sample_weight;
        }
    return PixelNeighborhood(min_color, max_color, weighted_color / total_weight, only_sky, only_water);
}

// Sample cloud coverage at the background's prior position. A moving
// foreground can reveal terrain faster than the terrain itself moves.
// Require camera translation before treating that change as parallax.
float adjust_cloud_history(vec2 current_uv, Reprojection motion, PixelNeighborhood neighborhood,
                           bool can_recover_background, float camera_travel, float motion_weight,
                           inout vec3 previous_color) {
    float cloud_reveal = smoothstep(0.018, 0.24, camera_travel);
    if (cloud_reveal <= 0.0) return 1.0;
    float motion_pixels = length(motion.pixels);
    vec4 previous_cloud = textureLod(colortex11, motion.history_uv, 0.0);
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

// Camera rotation alone does not separate two surfaces at different depths.
// Reject history as translation turns their depth difference into parallax.
float disocclusion_weight(float expected_distance, float previous_distance, float distance_error,
                          float camera_travel, float image_height) {
    float focal_length_pixels = 0.5 * image_height / length(gbufferProjectionInverse[1].xyz);
    float parallax_pixels =
        camera_travel * abs(1.0 / expected_distance - 1.0 / previous_distance) * focal_length_pixels;
    return smoothstep(0.02, 0.09, distance_error) * smoothstep(0.05, 0.90, parallax_pixels);
}

// Use the same relative depth break to locate and reject an edited blocker.
const float edited_depth_break = 0.025;

// Reconstructing a voxel address from half-float history range creates
// concentric acceptance bands on block planes. Classify the two sides of
// the current face. Consult an old blocker only for an actual depth break.
bool receiver_was_edited(Reprojection motion, HistorySurface previous, vec3 face, float expected_distance,
                         float distance_error) {
    if (motion.sky) return false;
    vec3 receiver = camera_to_grid(motion.position);
    if (brick_was_edited(ivec3(floor(receiver - face * lamp_receiver_bias)))
        || brick_was_edited(ivec3(floor(receiver + face * lamp_receiver_bias)))) return true;
    if (previous.sky || distance_error <= edited_depth_break) return false;
    // The measured depth belongs to the previous camera. Convert the
    // possible blocker back to the current frame before indexing its brick.
    vec3 previous_blocker = motion.previous_position * (previous.distance_to_eye / expected_distance);
    vec3 blocker_in_grid = camera_to_grid(previous_blocker - camera_displacement());
    return brick_was_edited(ivec3(floor(blocker_in_grid)));
}

// Geometry decides whether the previous receiver can be reused. Keep
// these tests separate from colour clipping and optical-layer blending.
struct HistoryValidity {
    float weight;
    float expected_distance;  // blocks from the previous eye to the reprojected receiver
    float distance_error;     // relative, with a full mismatch for sky vs. geometry
    float disocclusion;
    float light_change;
    bool receiver_edited;
};

HistoryValidity assess_history(Reprojection motion, HistorySurface previous, vec3 face, float camera_travel,
                               float image_height) {
    float expected_distance = motion.sky ? sky_history_distance : max(length(motion.previous_position), 0.1);
    float distance_error =
        motion.sky != previous.sky ? 1.0 : abs(previous.distance_to_eye - expected_distance) / expected_distance;
    float disocclusion = disocclusion_weight(expected_distance, previous.distance_to_eye, distance_error,
                                             camera_travel, image_height);
    // A cutout can cross a stationary background even with a still camera.
    // The newly visible pixel has no record of the departing vertex, so
    // bound its travel at the old depth using the same two wind phases.
    if (motion.foliage || previous.foliage) {
        float plant_range = motion.foliage ? expected_distance : previous.distance_to_eye;
        float sway_pixels = length(wind_travel(previous_wind_delta())) / render_pixel_span(plant_range);
        float different_layer = motion.foliage != previous.foliage ? 1.0 : smoothstep(0.02, 0.09, distance_error);
        disocclusion = max(disocclusion, different_layer * smoothstep(0.0, 1.0, sway_pixels));
    }
    float history_weight = 1.0 - disocclusion;
    bool receiver_edited = receiver_was_edited(motion, previous, face, expected_distance, distance_error);
    if (receiver_edited && distance_error > edited_depth_break) history_weight = 0.0;

    // Focused sunlight slides over otherwise fixed surfaces. Compare
    // both light fields at the same point, independent of camera motion.
    float light_change = motion.sky ? 0.0 : max(held_light_change(motion.position),
                                               1.0 - exp2(-8.0 * motion.light_change));
    history_weight *= 1.0 - light_change;
    if (motion.actor != previous.actor)
        history_weight = 0.0;
    else if (motion.actor)
        history_weight *= (motion.hand ? 0.94 : 0.24) * (1.0 - smoothstep(0.025, 0.12, distance_error));

    return HistoryValidity(history_weight, expected_distance, distance_error, disocclusion, light_change,
                           receiver_edited);
}

vec3 accumulate_color(ivec2 pixel, vec4 current_sample, Reprojection motion, float overlay_alpha) {
    ivec2 render_size = textureSize(colortex7, 0);
    vec2 previous_uv = motion.history_uv;
    float motion_pixels = length(motion.pixels);
    float camera_travel = length(camera_displacement());
    // A turn can move a pixel without translating the camera. Use image
    // motion for filtering and camera travel for depth-based rejection.
    float motion_weight = smoothstep(0.035, 0.82, motion_pixels);
    PixelNeighborhood neighborhood = sample_neighborhood(pixel, render_size, current_sample.rgb, motion);
    // End sky pixels are integrated at the display centre. Reusing
    // a static direction would drag the planet and its moving rings.
    // Retain ordinary subpixel coverage along real raster silhouettes.
    if (is_end && neighborhood.only_sky && overlay_alpha == 0.0) {
        return current_sample.rgb;
    }
    vec3 color = mix(current_sample.rgb, neighborhood.filtered_color, 0.93 * motion_weight);

    // A camera cut or a newly visible pixel has no usable previous sample.
    bool inside_screen = all(lessThan(abs(previous_uv - 0.5), vec2(0.5)));
    if (camera_travel >= 12.0 || !motion.in_front || !inside_screen) return color;

    vec4 history = motion_weight > 0.01 ? sample_cubic_history(colortex10, previous_uv)
                                        : nearest_history(colortex10, previous_uv);
    vec3 previous_color = history.rgb;
    if (any(isnan(previous_color)) || any(isinf(previous_color))) previous_color = current_sample.rgb;
    HistorySurface previous = previous_surface(history.a);
    bool interface_normal = current_sample.w >= GLASS_TAG || current_sample.w == EMISSIVE_SHEET_TAG;
    vec3 face = interface_normal ? octDecode(texelFetch(colortex5, pixel, 0).xy)
                                 : octDecode(texelFetch(colortex3, pixel, 0).xy);
    HistoryValidity validity = assess_history(motion, previous, face, camera_travel, float(render_size.y));
    float history_weight = validity.weight;
    if (render_clouds && isEyeInWater != 1 && !motion.actor && !previous.actor && overlay_alpha == 0.0) {
        bool can_recover_background = !motion.liquid && current_sample.w < GLASS_TAG
                                      && (!motion.sky || neighborhood.only_sky) && previous.sky == motion.sky;
        history_weight *= adjust_cloud_history(uv, motion, neighborhood, can_recover_background, camera_travel,
                                               motion_weight, previous_color);
    }

    // History weight decides how much of the previous sample survives.
    // The clipping decision is separate. Thin edges can miss the whole
    // current 3x3 footprint at one jitter phase and still be valid.
    vec3 clamped_history = clamp(previous_color, neighborhood.min_color, neighborhood.max_color);
    bool moving_interface = (motion.liquid || current_sample.w >= GLASS_TAG) && (motion.foliage || previous.foliage);
    if (moving_interface && motion.foliage != previous.foliage) history_weight = 0.0;
    bool stable_geometry =
        !motion.actor && !previous.actor && !motion.liquid && (!neighborhood.only_sky || !previous.sky);
    // A glass edit can affect only a fraction of the lamp as seen from
    // here. Limit reuse to colours supported by the current footprint.
    // Unchanged pixels keep their subpixel samples, even in a rebuilt tile.
    bool lamp_path_changed =
        !motion.sky && lamp_paths_edited(ivec3(floor(camera_to_grid(motion.position) + face * lamp_receiver_bias)));
    bool edit_requires_clipping = validity.receiver_edited || lamp_path_changed;
    float unclipped_weight = stable_geometry && !edit_requires_clipping
                                 ? (1.0 - validity.disocclusion) / (1.0 + 0.5 * motion_pixels)
                                 : 0.0;
    if (motion.parallax_depth > 0.0 && camera_travel > 1e-4) {
        float parallax_slip = smoothstep(0.0005, 0.015, camera_travel)
                              * smoothstep(0.012, 0.06, abs(previous.distance_to_eye - validity.expected_distance));
        unclipped_weight *= 1.0 - parallax_slip;
        history_weight *= 1.0 - 0.45 * parallax_slip;
    }

    // Relax clipping for water only inside its silhouette. The same
    // optical agreement also governs how much history to retain below.
    float water_history_support = 0.0;
    if (neighborhood.only_water && !edit_requires_clipping && !previous.actor && !previous.sky) {
        water_history_support = (1.0 - motion_weight) * motion.optical_confidence
                                * (1.0 - smoothstep(0.005, 0.025, validity.distance_error));
    }
    unclipped_weight = max(unclipped_weight, water_history_support);
    if (moving_interface) unclipped_weight = 0.0;
    unclipped_weight *= 1.0 - validity.light_change;
    vec3 history_to_blend = mix(clamped_history, previous_color, unclipped_weight);

    float contrast =
        abs(luminance(history_to_blend - color)) / (0.06 + luminance(color) + luminance(history_to_blend));
    history_weight *= mix(0.926, mix(0.85, 0.68, smoothstep(1.0, 28.0, motion_pixels)), motion_weight);
    history_weight /= 1.0 + 0.86 * motion_weight * contrast * (1.0 - unclipped_weight);

    // The cloud pass already accumulates subpixel history. Do not
    // accumulate it twice at full strength. Keep silhouette AA.
    if (neighborhood.only_sky && current_sample.a < SKY_TAG) history_weight *= 0.65;
    if (motion.liquid) {
        float water_shift_pixels = camera_travel * float(render_size.y) / validity.expected_distance;
        float water_retention =
            mix(0.70, mix(0.63, 0.24, smoothstep(5.0, 16.0, water_shift_pixels)), motion_weight);
        history_weight *= motion.optical_confidence * mix(water_retention, 1.0, water_history_support);
    }
    if (previous.tag == FORWARD_HISTORY || overlay_alpha > 0.0) {
        // Previous layer depth may belong to the background. Only reuse
        // locally supported colors, never a trail over a newly clear pixel.
        history_to_blend = clamped_history;
        history_weight *= previous.tag == FORWARD_HISTORY && overlay_alpha > 0.0 ? 1.0 - overlay_alpha : 0.0;
    }
    // Follow rapid illumination changes where they affect the image.
    // An interior with unchanged colour keeps its stable history.
    history_weight *= 1.0 - saturate(10.0 * flash_change()) * smoothstep(0.01, 0.21, contrast);
    color = mix(color, history_to_blend, history_weight * KV_TAA_HISTORY);
    return color;
}
