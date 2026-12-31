#define UPDATE_CLIPMAP
#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"
#include "/program/weather/discharge.glsl"
const ivec3 workGroups = ivec3(1, 1, 1);
layout(local_size_x = 1, local_size_y = 1) in;
// GLSL 4.30 does not define integer % for negative operands. Keep
// the remainder of a moving world coordinate in [0, period) even
// as the wind carries it across zero, independently on each axis.
ivec2 wrap_cell_origin(ivec2 position, int period) {
    ivec2 remainder = position - (position / period) * period;
    return remainder + ivec2(lessThan(remainder, ivec2(0))) * period;
}

// Apply ICE_AXES in integer fifths before converting the wrapped camera
// position to float. This preserves texture phase at the world border.
vec4 ice_coordinates(float seconds) {
    ivec2 eye = cameraPositionInt.xz;
    ivec2 fifths = ivec2(4 * eye.x + 3 * eye.y, -3 * eye.x + 4 * eye.y);
    vec2 residual = ICE_AXES * cameraPositionFract.xz;
    vec2 pattern = vec2(wrap_cell_origin(fifths, 5 * ICE_PATTERN_PERIOD)) * 0.2 + residual - seconds * ICE_WIND;
    vec2 region = vec2(wrap_cell_origin(fifths, 5 * ICE_REGION_PERIOD)) * 0.2 + residual - seconds * ICE_REGION_WIND;
    return fract(vec4(pattern / float(ICE_PATTERN_PERIOD), region / float(ICE_REGION_PERIOD)));
}

void main() {
    const ivec4 pitch = ivec4(14, 36, 96, 224);
    bool reset = cloud_state_valid == 0;
    // Integrate the timer across the Iris 3600 s wrap. A cut refreshes
    // lighting without throwing away still-resident convection templates.
    float elapsed_seconds = reset ? 0.0 : frameTimeCounter - previous_frame_seconds;
    if (elapsed_seconds < -1800.0) elapsed_seconds += 3600.0;
    // One cycle moves the launch sites 80 x 32 metres. After 4096
    // cycles both offsets wrap exactly in the 16-bit site coordinates.
    float seconds = reset ? frameTimeCounter : precipitation_seconds + elapsed_seconds;
    int cycles = int(floor(seconds / precipitation_cycle_seconds));
    precipitation_seconds = seconds - float(cycles) * precipitation_cycle_seconds;
    precipitation_cycle = ((reset ? 0 : precipitation_cycle) + cycles) & 4095;
    cloud_delta_seconds = elapsed_seconds * KV_WIND;
    cloud_seconds = reset ? frameTimeCounter * KV_WIND : cloud_seconds + cloud_delta_seconds;
    float simulation_time = cloud_seconds;
    vec2 drift = CLOUD_WIND * simulation_time;
    ivec2 origin = cameraPositionInt.xz - ivec2(floor(drift));
    vec2 residual = cameraPositionFract.xz - fract(drift);
    bool jump = reset;
    for (int level_index = 0; level_index < cloud_level_count; level_index++) {
        int period = pitch[level_index] * cloud_scroll_step;
        ivec2 remainder = wrap_cell_origin(origin, period);
        ivec2 nearest_step = ivec2(floor((vec2(remainder) + residual) / float(period) + 0.5));
        ivec2 center = ((origin - remainder) / period + nearest_step) * cloud_scroll_step;
        ivec2 delta = reset ? ivec2(cloud_window_width)
                            : clamp(center - cloud_windows[level_index].xy, -cloud_window_width, cloud_window_width);
        jump = jump || any(greaterThanEqual(abs(delta), ivec2(32)));
        cloud_windows[level_index] = ivec4(center, delta);
        cloud_grid_offsets[level_index] = vec4(vec2(origin - center * pitch[level_index]) + residual, pitch[level_index],
                                          1.0 / float(pitch[level_index]));
    }
    vec3 sun = world_sun_direction();
    float change = reset ? 1.0 : max(abs(previous_rain - rainStrength), abs(previous_thunder - thunderStrength));
    // Keep the cloud history and density field through a normal sunset.
    // Only cloud columns storing projected light need to switch directions.
    bool switched = (sun.y < LIQUID_TWILIGHT) != (previous_cloud_sun.y < LIQUID_TWILIGHT);
    refresh_cloud_material = int(jump || distance(sun, previous_cloud_sun) > 0.03 || abs(cloud_delta_seconds) > 2.0 || change > 0.06);
    refresh_optical_depth = int(refresh_cloud_material != 0 || switched);
    cloud_refresh_mask = change > 0.0021 ? 0 : change > 0.00055 ? 1 : 3;
    previous_cloud_sun = sun;
    previous_rain = rainStrength;
    previous_thunder = thunderStrength;
    detail_origin_xz = vec2(wrap_cell_origin(origin, 1000)) + residual;
    updraft_turns = fract(simulation_time / 384.0);
    ice_phase_uv = ice_coordinates(simulation_time);
    weather_drift_uv = fract(vec4(3.3, -1.4, -2.1, 2.8) * (simulation_time / 32768.0));
    // Precipitation and lightning share the weather column even when
    // clouds are hidden. Fade particles as the observer crosses the deck.
    if (rainStrength > 0.0) {
        CloudColumn overhead = forecast_at_offset(vec2(0.0), drift);
        precipitation_ceiling = overhead.deck_base + 0.36 * overhead.deck_thickness - cameraPosition.y;
    } else {
        precipitation_ceiling = CLOUD_SKY;
    }
    update_discharge(reset, elapsed_seconds, drift);
    previous_frame_seconds = frameTimeCounter;
    cloud_state_valid = 1;
}
