layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(8, 320, 1);

#include "/lib/light/field.glsl"
#include "/lib/light/daylight.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"

vec3 probe_sunlight(vec3 center, uvec2 voxel, uint kind) {
    vec3 direction = key_light_direction();
    if (kind == KV_WATER) {
        WaterExit path;
        return trace_sun_through_water(center, direction, refracted_sun_direction(direction), path);
    }
    if (kind == KV_SOLID) return vec3(0.0);
    vec3 eye_offset = center - eye_in_grid();
    vec3 transmission = solar_visibility(eye_offset, direction, voxel_sky_access(voxel));
    if (direction.y > 0.04 && peak(transmission) > 0.01) transmission *= cloud_shadow(eye_offset);
    return transmission;
}

// This dispatch runs once per frame before any history consumer. Only
// the first invocation publishes the viewport and both handheld lights.
void record_frame_history() {
    int frame_slot = current_frame_slot();
    raster_viewports[frame_slot] = camera_ready()
        ? RasterViewport(current_jitter_uv(), render_extent())
        : RasterViewport(vec2(0.0), vec2(0.0));
    for (int hand = 0; hand < 2; ++hand) {
        int slot = hand_history_index(frame_slot, hand);
        hand_sources[slot] = held_source(hand);
        hand_offsets[slot] = vec4(held_offset(hand), 0.0);
    }
}

void main() {
    if (gl_GlobalInvocationID == uvec3(0)) record_frame_history();
    ivec3 probe_cell = probe_coordinates(gl_GlobalInvocationID.xy);
    ivec3 cell = probe_grid_origin() + probe_cell;
    vec3 center = vec3(cell) + 0.5;
    uvec2 voxel = load_voxel(cell);
    uint kind = voxel_kind(voxel);
    uint transmission = packUnorm4x8(vec4(probe_sunlight(center, voxel, kind), 0.0));
    uvec2 entry = stationary_lamp_field(cell);
    if (kind != KV_UNKNOWN && kind != KV_SOLID && has_moving_lights()) {
        // Probes store mean incident energy and its directional first moment.
        // Preserve the stationary field and add each hand once, before packing.
        vec3 stationary = unpack_radiance(entry.y);
        vec3 held_energy = vec3(0.0);
        vec3 held_moment = vec3(0.0);
        for (int hand = 0; hand < 2; hand++) {
            HeldLight light;
            if (!held_light_at(hand, center, light)) continue;
            vec3 incoming = light.radiance * lamp_segment_transmission(center, light.to_light, ivec3(-1));
            held_energy += incoming * 0.25;
            held_moment += light.direction * (luminance(incoming) * 0.25);
        }
        vec3 stationary_moment = light_direction_moment(entry) * luminance(stationary);
        entry = pack_incident_light(transmission, stationary + held_energy, held_moment + stationary_moment);
    } else {
        // The high byte carries the existing lamp moment.
        entry.x = (entry.x & ~radiance_mask) | transmission;
    }
    probe_data[direct_probe_base + probe_grid_index(probe_cell)] = entry;
}
