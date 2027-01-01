// The global histogram and the local guide share the same black level.
const float exposure_luminance_floor = 1e-5;

float log_luminance(vec3 linear_rgb) {
    return log2(max(luminance(linear_rgb), exposure_luminance_floor));
}

// X is the current pixel after bloom and weather. YZW are the first three
// coarser guide mips from the original scene. Reject levels across strong
// edges before converting the local correction from stops to a linear gain.
float local_exposure_gain(vec4 log_luma_pyramid, float ev_stops, float strength) {
    vec4 stops_above_midgrey = log_luma_pyramid + ev_stops - log2(0.18);
    vec4 highlight_compression = -2.5 * smoothstep(1.25, 6.75, stops_above_midgrey);
    vec3 level_diff_ev = abs(stops_above_midgrey.yzw - stops_above_midgrey.xxx);
    vec3 edge_gate = vec3(0.35, 0.26, 0.19) * (1.0 - smoothstep(0.45, 2.0, level_diff_ev));
    return exp2(
        strength
        * (highlight_compression.x + dot(edge_gate, highlight_compression.yzw - highlight_compression.xxx)));
}

// A half-resolution bloom pixel covers two display pixels. Sample each
// footprint once so a point light cannot fall between the Gaussian taps.
// Keep the center luminance for local exposure even with bloom disabled.
const int bloom_radius = KV_BLOOM > 0.0 ? 9 : 0;
const float bloom_sigma = 3.68; // half-resolution pixels

float bloom_weight(float offset) {
    float radius = offset / bloom_sigma;
    return exp(-0.5 * radius * radius);
}

// Extract the same flux that final.fsh removes before adding the blur.
vec3 bloom_flux(vec3 linear_rgb) {
    float luma = max(0.0, luminance(linear_rgb));
    return linear_rgb * (luma / (luma + 0.155));
}
