#include "/lib/sky/lightning.glsl"
#include "/lib/temporal/history_filter.glsl"
#include "/program/post/history_validation.glsl"
uniform sampler2D colortex9, colortex10, colortex11;

// The current frame gives us both a colour range for history clipping and
// a filtered fallback when the previous frame cannot be used.
struct PixelNeighborhood {
    vec3 min_color;
    vec3 max_color;
    vec3 filtered_color;
    bool has_actor;
    bool has_print;
    bool foliage_edge;
    bool only_sky;
    bool only_water;
};

PixelNeighborhood sample_neighborhood(ivec2 pixel, ivec2 render_size, vec3 center_color, Reprojection motion) {
    vec3 min_color = center_color, max_color = min_color;
    bool has_actor = false;
    bool has_print = false;
    bool has_foliage = false;
    bool only_foliage = true;
    bool only_sky = motion.sky;
    bool only_water = motion.liquid;
    vec2 jitter = current_jitter_pixels();
    vec3 weighted_color = vec3(0.0);
    float total_weight = 0.0;
    for (int offset_x = -1; offset_x <= 1; offset_x++)
        for (int offset_y = -1; offset_y <= 1; offset_y++) {
            vec4 neighbor =
                texelFetch(colortex7, clamp(pixel + ivec2(offset_x, offset_y), ivec2(0), render_size - 1), 0);
            vec3 neighbor_color = neighbor.rgb;
            has_actor = has_actor || neighbor.w == ACTOR_TAG;
            has_print = has_print || is_glass_print(neighbor.w);
            has_foliage = has_foliage || neighbor.w == FOLIAGE_TAG;
            only_foliage = only_foliage && neighbor.w == FOLIAGE_TAG;
            only_sky = only_sky && is_sky_tag(neighbor.w);
            only_water = only_water && is_water_tag(neighbor.w);
            min_color = min(min_color, neighbor_color);
            max_color = max(max_color, neighbor_color);
            vec2 sample_offset = vec2(offset_x, offset_y) - jitter;
            float sample_weight =
                exp2(-4.5 * dot(sample_offset, sample_offset)) / (1.0 + 0.5 * luminance(neighbor_color));
            weighted_color += sample_weight * neighbor_color;
            total_weight += sample_weight;
        }
    return PixelNeighborhood(min_color, max_color, weighted_color / total_weight, has_actor, has_print,
                             has_foliage && !only_foliage, only_sky, only_water);
}

// Sample cloud coverage at the background's prior position. A moving
// foreground can reveal terrain faster than the terrain itself moves.
// Require camera translation before treating that change as parallax.
float adjust_cloud_history(vec2 current_uv, Reprojection motion, PixelNeighborhood neighborhood,
                           bool can_recover_background, float camera_travel, float motion_weight,
                           inout vec3 previous_color) {
    float cloud_reveal = smoothstep(0.018, 0.24, camera_travel);
    if (cloud_reveal <= 0.0) return 1.0;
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
        float cloud_parallax = motion_weight * (1.0 - smoothstep(0.25, 1.0, motion.travel_pixels));
        cloud_reuse = 0.88 * cloud_confidence * (1.0 - 0.15 * cloud_parallax);
        previous_color =
            mix(previous_color, clamp(adjusted_history, neighborhood.min_color, neighborhood.max_color),
                cloud_response * cloud_confidence);
    }
    return 1.0 - cloud_response * (1.0 - cloud_reuse);
}

// Thin edges can miss all nine current taps at one jitter phase.
// A valid sample can survive even when only its clipped colour is safe.
struct HistoryWeights {
    float reuse;          // fraction of history that remains valid
    float unclipped;      // fraction allowed outside the current colour range
    float water_support;  // agreement over an all-water footprint
};

HistoryWeights history_weights(Reprojection motion, HistorySurface previous, HistoryValidity validity,
                               PixelNeighborhood neighborhood, float camera_travel, float motion_weight) {
    float reuse = validity.weight;
    // Streaming terrain can replace sky without moving the camera. Retain
    // edge coverage, but never carry an unbounded sun disc onto a new face.
    bool closing_gap = motion.foliage && previous.tag == FOLIAGE_GAP_HISTORY;
    bool stable_geometry = !validity.involves_actor && !motion.liquid && !neighborhood.only_sky
                           && (motion.sky == previous.sky || closing_gap);
    float unclipped_weight = stable_geometry && !validity.edit_requires_clipping
                                 ? (1.0 - validity.disocclusion) / (1.0 + 0.5 * motion.travel_pixels)
                                 : 0.0;
    if (motion.parallax_depth > 0.0 && camera_travel > 1e-4) {
        float parallax_slip = smoothstep(0.0005, 0.015, camera_travel)
                              * smoothstep(0.012, 0.06, abs(previous.distance_to_eye - validity.expected_distance));
        unclipped_weight *= 1.0 - parallax_slip;
        reuse *= 1.0 - 0.45 * parallax_slip;
    }

    // Relax clipping for water only inside its silhouette. The same
    // optical agreement also governs how much history to retain below.
    float water_history_support = 0.0;
    bool previous_world_surface = !previous.actor && !previous.sky;
    if (neighborhood.only_water && previous_world_surface && !validity.edit_requires_clipping) {
        water_history_support = (1.0 - motion_weight) * motion.optical_confidence
                                * (1.0 - smoothstep(0.005, 0.025, validity.distance_error));
    }
    unclipped_weight = max(unclipped_weight, water_history_support);
    // One phase can miss a tiny gap in all nine taps. Keep its coverage
    // on a still leaf, including behind glass. When the background is
    // exposed, bound the old colour to avoid a trail.
    if (motion.foliage || previous.foliage) {
        unclipped_weight *= motion.foliage && !motion.liquid ? 1.0 - motion_weight : 0.0;
    }
    unclipped_weight *= 1.0 - validity.light_change;
    return HistoryWeights(reuse, unclipped_weight, water_history_support);
}

vec3 accumulate_color(ivec2 pixel, vec4 current_sample, Reprojection motion, float overlay_alpha,
                      inout float history_tag) {
    ivec2 render_size = textureSize(colortex7, 0);
    vec2 previous_uv = motion.history_uv;
    float camera_travel = length(camera_displacement());
    // A turn can move a pixel without translating the camera. Use image
    // motion for filtering and camera travel for depth-based rejection.
    float motion_weight = smoothstep(0.035, 0.82, motion.travel_pixels);
    PixelNeighborhood neighborhood = sample_neighborhood(pixel, render_size, current_sample.rgb, motion);
    // End sky pixels are integrated at the display centre. Reusing
    // a static direction would drag the planet and its moving rings.
    // Retain ordinary subpixel coverage along real raster silhouettes.
    if (is_end && neighborhood.only_sky && overlay_alpha == 0.0) {
        return current_sample.rgb;
    }
    // Camera motion omits animation. Reconstruct the pixel centre even
    // at rest on a skin or its silhouette, using the current jitter.
    bool actor_in_filter = neighborhood.has_actor
                           && (current_sample.a == ACTOR_TAG || current_sample.a == OPAQUE_TAG
                               || current_sample.a == FOLIAGE_TAG || motion.sky);
    if (actor_in_filter && !motion.actor && overlay_alpha == 0.0) history_tag = ACTOR_EDGE_HISTORY;
    // A clear texel next to a rim also inherits paint from reconstruction.
    // Retire the whole footprint when the rim moves, including that fringe.
    bool print_in_filter = neighborhood.has_print && !actor_in_filter && !motion.hand && overlay_alpha == 0.0;
    if (print_in_filter) history_tag = GLASS_PRINT_HISTORY;
    // Reconstruct cutout boundaries at the pixel centre. Leave continuous
    // leaf surfaces on the ordinary path to retain the texture detail.
    if (neighborhood.foliage_edge && history_tag == SKY_HISTORY) history_tag = FOLIAGE_GAP_HISTORY;
    bool reconstruct = actor_in_filter || print_in_filter || neighborhood.foliage_edge;
    float reconstruction = reconstruct ? 1.0 : 0.93 * motion_weight;
    vec3 color = mix(current_sample.rgb, neighborhood.filtered_color, reconstruction);

    // A camera cut or a newly visible pixel has no usable previous sample.
    bool inside_screen = all(lessThan(abs(previous_uv - 0.5), vec2(0.5)));
    if (camera_travel >= camera_cut_distance || !motion.in_front || !inside_screen) return color;

    vec4 history = motion_weight > 0.01 ? sample_cubic_history(colortex10, previous_uv)
                                        : nearest_history(colortex10, previous_uv);
    if (history.a == ACTOR_EDGE_HISTORY && !actor_in_filter) return color;
    // The rim can move many pixels while the sky seen through it stays
    // still. Its old colour cannot become history for that revealed sky.
    if (print_in_filter != (history.a == GLASS_PRINT_HISTORY)) return neighborhood.filtered_color;
    vec3 previous_color = history.rgb;
    if (any(isnan(previous_color)) || any(isinf(previous_color))) previous_color = current_sample.rgb;
    HistorySurface previous = previous_surface(history.a);
    // Glass and water carry the optical hit, not its neighbouring material
    // tags. A class change also identifies a gap at a displaced sample.
    if (motion.foliage != previous.foliage) color = neighborhood.filtered_color;
    HistoryValidity validity = assess_history(motion, previous, actor_in_filter, camera_travel, float(render_size.y));
    bool optical = motion.liquid || is_glass_tag(current_sample.a);
    if (render_clouds && isEyeInWater != 1 && !validity.involves_actor && overlay_alpha == 0.0) {
        bool sky_edge = motion.sky && !neighborhood.only_sky;
        bool same_layer = previous.sky == motion.sky;
        bool can_recover_background = !optical && !sky_edge && same_layer;
        validity.weight *= adjust_cloud_history(uv, motion, neighborhood, can_recover_background,
                                                camera_travel, motion_weight, previous_color);
    }

    HistoryWeights weights = history_weights(motion, previous, validity, neighborhood, camera_travel, motion_weight);
    float history_weight = weights.reuse;
    if (print_in_filter) {
        // The image seen through the painted texel still has its own
        // parallax. Keep only locally supported colour during motion.
        weights.unclipped = 0.0;
        history_weight *= 1.0 - motion_weight;
    }
    vec3 clamped_history = clamp(previous_color, neighborhood.min_color, neighborhood.max_color);
    vec3 history_to_blend = mix(clamped_history, previous_color, weights.unclipped);

    if (actor_in_filter) {
        // A changing pose can move the texture without changing its depth.
        // Measure the discrepancy relative to the local skin contrast.
        float range = luminance(neighborhood.max_color - neighborhood.min_color);
        float change = luminance(abs(history_to_blend - color)) / (0.002 + range);
        history_weight *= 1.0 - smoothstep(0.30, 0.68, change);
    }

    float contrast =
        abs(luminance(history_to_blend - color)) / (0.06 + luminance(color) + luminance(history_to_blend));
    history_weight *= mix(0.926, mix(0.85, 0.68, smoothstep(1.0, 28.0, motion.travel_pixels)), motion_weight);
    history_weight /= 1.0 + 0.86 * motion_weight * contrast * (1.0 - weights.unclipped);

    // The cloud pass already accumulates subpixel history. Do not
    // accumulate it twice at full strength. Keep silhouette AA.
    if (neighborhood.only_sky && current_sample.a < SKY_TAG) history_weight *= 0.65;
    if (motion.liquid) {
        float water_shift_pixels = camera_travel * float(render_size.y) / validity.expected_distance;
        float water_retention =
            mix(0.70, mix(0.63, 0.24, smoothstep(5.0, 16.0, water_shift_pixels)), motion_weight);
        history_weight *= motion.optical_confidence * mix(water_retention, 1.0, weights.water_support);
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
    return mix(color, history_to_blend, history_weight * KV_TAA_HISTORY);
}
