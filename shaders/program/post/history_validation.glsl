#include "/lib/light/history.glsl"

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
bool receiver_was_edited(Reprojection motion, HistorySurface previous, float expected_distance,
                         float distance_error) {
    if (motion.sky) return false;
    vec3 receiver = camera_to_grid(motion.position);
    if (brick_was_edited(ivec3(floor(receiver - motion.face * lamp_receiver_bias)))
        || brick_was_edited(ivec3(floor(receiver + motion.face * lamp_receiver_bias)))) return true;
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
    bool involves_actor;
    bool edit_requires_clipping;
};

HistoryValidity assess_history(Reprojection motion, HistorySurface previous, bool actor_in_filter,
                               float camera_travel, float image_height) {
    float expected_distance = motion.sky ? sky_history_distance : max(length(motion.previous_position), 0.1);
    float distance_error =
        motion.sky != previous.sky ? 1.0 : abs(previous.distance_to_eye - expected_distance) / expected_distance;
    // A filtered print spans two depths. Its presence, verified before
    // this point, is the correspondence test for that footprint.
    if (previous.tag == GLASS_PRINT_HISTORY) distance_error = 0.0;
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
    bool receiver_edited = receiver_was_edited(motion, previous, expected_distance, distance_error);
    if (receiver_edited && distance_error > edited_depth_break) history_weight = 0.0;

    // Focused sunlight slides over otherwise fixed surfaces. Compare
    // both light fields at the same point, independent of camera motion.
    float light_change = motion.sky ? 0.0 : max(held_light_change(motion.position),
                                               1.0 - exp2(-8.0 * motion.light_change));
    history_weight *= 1.0 - light_change;
    // A jittered sample can land on either side of a stationary silhouette.
    // Only allow that change of coverage while the actor still contributes.
    if (motion.actor != previous.actor && !actor_in_filter)
        history_weight = 0.0;
    else if (motion.actor && previous.actor) {
        history_weight *= 1.0 - smoothstep(0.025, 0.12, distance_error);
        // Hands and refracted actors do not have a direct skin footprint.
        if (!actor_in_filter) history_weight *= motion.hand ? 0.94 : 0.24;
    }

    // A lamp edit can affect just part of a reflected or transmitted
    // source. Keep subpixel history but constrain it to this frame's colours.
    vec3 lamp_receiver = camera_to_grid(motion.position) + motion.face * lamp_receiver_bias;
    bool lamp_path_changed = !motion.sky && lamp_paths_edited(ivec3(floor(lamp_receiver)));
    bool edit_requires_clipping = receiver_edited || lamp_path_changed;
    return HistoryValidity(history_weight, expected_distance, distance_error, disocclusion, light_change,
                           actor_in_filter || motion.actor || previous.actor, edit_requires_clipping);
}
