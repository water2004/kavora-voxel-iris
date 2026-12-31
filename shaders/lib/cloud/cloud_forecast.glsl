#include "/lib/cloud/cloud_column.glsl"
#include "/lib/cloud/front.glsl"
uniform sampler2D cloudSea;

// Use three differently oriented spectra. Reduce the phase with integer
// arithmetic before converting to float, including for negative positions.
CloudColumn forecast_column(ivec2 column_cell) {
    vec2 origin = weather_seed_offset();
    vec2 uv = vec2(column_cell & 32767) * (1.0 / 32768.0) + origin;
    ivec2 rotated_cell = ivec2(7 * column_cell.x - 11 * column_cell.y, 11 * column_cell.x + 7 * column_cell.y);
    vec2 front = vec2(rotated_cell & 1048575) * (1.0 / 1048576.0) + origin.yx;
    WeatherFront air = sample_front(uv + weather_drift_uv.xy);
    WeatherFront region = sample_front(front - weather_drift_uv.zw);
    WeatherFront cells = sample_front(uv.yx + weather_drift_uv.zw);
    // The moving fronts establish whole banks. Keep fine turbulence
    // subordinate to their outline and let the 3D field form the edges.
    float humidity = mix(region.humidity, air.humidity, 0.51);
    float lift = mix(cells.lift, air.lift, 0.62);
    float moisture = humidity + 0.039 * air.turbulence.x + 0.026 * region.turbulence.x;
    float convection = lift + 0.042 * cells.turbulence.y + 0.034 * region.turbulence.y;

    float rain = saturate(rainStrength);
    float storm = saturate(thunderStrength);
    // Tilt the entire rain deck with the front. Variation much smaller
    // than the depth of the layer belongs to the volumetric erosion,
    // not to the altitude of a whole column.
    float base_offset = 340.0 * (lift - 0.47) - 272.0 * (humidity - 0.44)
                        + 56.0 * cells.turbulence.y + 43.0 * air.turbulence.y;
    float base = storm_deck_base(rain, storm, base_offset);
    float thickening = 575.0 * (humidity - 0.44) + 394.0 * (lift - 0.47)
                       + 84.0 * air.turbulence.x + 65.0 * region.turbulence.y;
    // The sea-of-clouds texture contains only the top surface. Keep
    // the base continuous where rain and lightning meet the deck.
    if (deck_fraction() > 0.0) {
        vec2 crest_uv = 2.0 * uv + 0.018 * vec2(cells.turbulence.x, air.turbulence.y);
        float crest = textureLod(cloudSea, fract(crest_uv), 0.0).r - 0.5;
        thickening += (390.0 + 395.0 * lift) * crest;
    }
    float span = storm_deck_thickness(rain, storm, thickening);
    span = min(span, CLOUD_BASE + CLOUD_EXTENT - base);
    float drying = (1.0 - rain) * mix(0.36, 0.047, smoothstep(0.22, 0.68, humidity));
    moisture += 0.22 * rain + 0.23 * storm - drying;
    convection += 0.11 * rain + 0.39 * storm - 0.66 * drying;
    // When coverage falls, first clear the spaces between humid banks.
    // The two curves meet at zero and one and are both monotonic.
    float cover = cloud_coverage();
    float fraction = saturate(cover);
    float humid_zone = smoothstep(0.36, 0.69, humidity);
    float retention = mix(fraction * fraction, fraction * (2.0 - fraction), humid_zone);
    vec2 available = vec2(moisture, convection) * mix(retention, fraction, rain);
    available += 0.48 * max(0.0, cover - 1.0);
    available = clamp(available, 0.0, 1.0);
    return CloudColumn(available.x, available.y, base, span);
}

// Use the same wind-relative coordinate as the material grid. Split the
// integer origin from the local offset to retain precision at the world border.
CloudColumn forecast_at_offset(vec2 eye_offset, vec2 drift) {
    ivec2 column = cameraPositionInt.xz + ivec2(floor(cameraPositionFract.xz + eye_offset - drift));
    return forecast_column(column);
}
