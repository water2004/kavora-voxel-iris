#ifndef KV_LIGHT_HISTORY
#define KV_LIGHT_HISTORY
#include "/lib/light/lamp_cache.glsl"
#include "/lib/core/frame_history.glsl"

// A camera can move while a light stays in the same hand. Measure the
// displacement of the actual source in world space, including rotation.
// A removed light has no current reach, but still has a previous reach.
float held_light_change(vec3 eye_offset) {
    if (frameCounter <= 1) return 1.0;
    float change = 0.0;
    for (int hand = 0; hand < 2; ++hand) {
        int slot = hand_history_index(current_frame_slot(), hand);
        int previous_slot = hand_history_index(previous_frame_slot(), hand);
        vec4 source = hand_sources[slot];
        vec4 previous = hand_sources[previous_slot];
        float level = max(source.w, previous.w);
        if (level <= 0.0) continue;

        vec3 to_light = hand_offsets[slot].xyz - eye_offset;
        vec3 to_previous = hand_offsets[previous_slot].xyz - camera_displacement() - eye_offset;
        float reach = lamp_reach(level);
        float nearest = min(dot(to_light, to_light), dot(to_previous, to_previous));
        if (nearest >= reach * reach) continue;
        if (source != previous) return 1.0;

        // Use relative motion at the receiver, not the speed in pixels.
        // The same short-range falloff regularizes both the light and its rate.
        float travel = length(to_light - to_previous);
        change = max(change, saturate(2.0 * travel * inversesqrt(nearest + filament_spread_squared)));
    }
    return change;
}

bool lamp_field_updated(ivec3 cell) {
    return in_voxel_window(cell) && (tile_changes[receiver_tile_index(cell)] & lamp_field_changed) != 0u;
}

// Tile flags schedule work. They do not measure the radiance change at
// a pixel. Use the entire potentially affected area for validation, even
// if no ray from a cell centre happened to cross the edited geometry.
bool lamp_paths_edited(ivec3 receiver) {
    return in_voxel_window(receiver) && (tile_changes[receiver_tile_index(receiver)] & brick_light_changed) != 0u;
}
#endif
