// Converts linear RGB to log2 luminance for exposure metering and local exposure pyramids.
float logLight(vec3 linear_rgb) {
    return log2(max(luminance(linear_rgb), 1e-5));
}

// Local exposure compression: pulls down overly bright regions while preserving local micro-contrast
// using a 4-level log-luminance pyramid (center + mip 1, 2, 3).
float localExposure(vec4 log_luma_pyramid, float ev_stops, float strength) {
    vec4 stops_above_midgrey = log_luma_pyramid + ev_stops - log2(0.18);
    vec4 highlight_compression = -2.5 * smoothstep(1.25, 6.75, stops_above_midgrey);
    vec3 level_diff_ev = abs(stops_above_midgrey.yzw - stops_above_midgrey.xxx);
    vec3 edge_gate = vec3(0.35, 0.26, 0.19) * (1.0 - smoothstep(0.45, 2.0, level_diff_ev));
    return exp2(
        strength
        * (highlight_compression.x + dot(edge_gate, highlight_compression.yzw - highlight_compression.xxx)));
}

// Softly extracts high-intensity light energy for the bloom pass.
vec3 bloomFlux(vec3 linear_rgb) {
    float luma = max(0.0, luminance(linear_rgb));
    return linear_rgb * (luma / (luma + 0.155));
}
