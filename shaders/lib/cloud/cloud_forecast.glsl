uniform sampler2D cloudWeatherTex;

// Use three differently oriented spectra. Reduce the phase with integer
// arithmetic before converting to float, including for negative positions.
vec4 columnClimate(ivec2 column_cell) {
    vec2 origin = forecastOrigin();
    vec2 uv = vec2(column_cell & 32767) * (1.0 / 32768.0) + origin;
    ivec2 rotated_cell = ivec2(7 * column_cell.x - 11 * column_cell.y, 11 * column_cell.x + 7 * column_cell.y);
    vec2 front = vec2(rotated_cell & 1048575) * (1.0 / 1048576.0) + origin.yx;
    vec4 air = periodic2D(cloudWeatherTex, uv + weatherDrift.xy);
    vec4 region = periodic2D(cloudWeatherTex, front - weatherDrift.zw);
    vec4 cells = periodic2D(cloudWeatherTex, uv.yx + weatherDrift.zw);
    float moisture = 0.57 * air.x + 0.43 * region.x + 0.13 * cells.z;
    float convection = 0.61 * air.y + 0.39 * cells.y + 0.16 * region.w;

    // Stratiform water and vertical transport respond differently to rain.
    // Broad fronts and small cells influence both faces of the envelope.
    float rain = saturate(rainStrength);
    float storm = saturate(thunderStrength);
    vec4 fine_weather = periodic2D(cloudWeatherTex, uv * 8.0 - weatherDrift.xy * 3.0);
    float ceiling = mix(1530.0, 835.0, rain) - 284.0 * storm;
    float lapse = 365.0 * (air.y - 0.48) - 230.0 * (region.x - 0.45) + 94.0 * cells.w
                  + 175.0 * (fine_weather.y - 0.51) + 37.0 * fine_weather.z;
    float base = clamp(ceiling + lapse + KV_DECK_ALTITUDE + KV_RAIN_DECK_ALTITUDE * rain, 290.0, 2070.0);
    float span = clamp(348.0 + 84.0 * rain + 169.0 * storm + 584.0 * (air.x - 0.44) + 330.0 * (cells.y - 0.47)
                           + 91.0 * air.z + 340.0 * (fine_weather.x - 0.48) + 98.0 * fine_weather.w,
                       67.0, 1140.0);
    span = min(span * KV_DECK_THICKNESS * mix(1.0, KV_RAIN_DECK_THICKNESS, rain), CLOUD_BASE + CLOUD_EXTENT - base);
    // A dry air mass suppresses the whole column. Without this coupling a
    // missing low cloud is usually filled in by a different tower above it.
    // Rain closes those gaps gradually, before the continuous deck forms.
    // Recover broad humidity from the FFT before applying the dry front.
    // Fine cells remain in moisture, but cannot break up an entire bank
    // or grow an isolated tower in the middle of a dry air mass.
    const float fine_mode = 0.094 / 0.32;
    float front_humidity = mix(region.x - fine_mode * region.z, air.x - fine_mode * air.z, 0.45);
    float drying = (1.0 - rain) * mix(0.38, 0.037, smoothstep(0.27, 0.69, front_humidity));
    moisture += 0.22 * rain + 0.23 * storm - drying;
    convection += 0.11 * rain + 0.39 * storm - drying;
    return vec4(cloud_availability(moisture), cloud_availability(convection), base, span);
}
