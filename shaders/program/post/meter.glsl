#include "/lib/light/probe_grid.glsl"
uniform sampler2D colortex10;
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(1, 1, 1);
layout(std430, binding = KV_BIND_METER) buffer Meter {
    vec4 exposure;
};

// Compute shader auto-exposure meter: one 8x8 workgroup builds a 64-bin log-luminance
// histogram across a 128x72 grid of the linear HDR scene (colortex10), trims the darkest 12%
// and brightest 12% outliers, and smoothly adapts exposure.x over time.
shared uint histogram_bins[64];

void main() {
    uint thread_id = gl_LocalInvocationIndex;
    if (!camera_ready()) {
        if (thread_id == 0u) exposure = vec4(0.0);
        return;
    }
    histogram_bins[thread_id] = 0u;
    barrier();

    for (int sample_idx = 0; sample_idx < 144; sample_idx++) {
        ivec2 grid_xy = ivec2(gl_LocalInvocationID.xy) + 8 * ivec2(sample_idx & 15, sample_idx >> 4);
        vec2 sample_uv = (vec2(grid_xy) + 0.5) / vec2(128.0, 72.0);
        float sample_luma = luminance(textureLod(colortex10, sample_uv, 0.0).rgb);
        float bin_index = clamp((log2(max(1e-5, sample_luma)) + 12.0) * 4.0, 0.0, 63.0);
        atomicAdd(histogram_bins[uint(bin_index)], 1u);
    }
    barrier();
    if (thread_id != 0u) return;

    // Average log2 luminance over the middle 76% of pixels (12%..88% CDF).
    const float TOTAL_SAMPLES = 128.0 * 72.0;
    float cdf = 0.0;
    float trimmed_log_avg = 0.0;
    for (int bin_idx = 0; bin_idx < 64; bin_idx++) {
        float bin_fraction = float(histogram_bins[bin_idx]) / TOTAL_SAMPLES;
        float kept_fraction = max(0.0, min(cdf + bin_fraction, 0.88) - max(cdf, 0.12));
        trimmed_log_avg += kept_fraction * ((float(bin_idx) + 0.5) * 0.25 - 12.0);
        cdf += bin_fraction;
    }
    trimmed_log_avg /= 0.76;

    float sun_height = sunDir().y;
    float night_factor = 1.0 - smoothstep(-0.19, 0.04, sun_height);
    float twilight_offset = (sun_height + 0.018) / (sun_height < -0.018 ? 0.063 : 0.119);
    float prior_ev = log2(mix(0.87, 1.45, night_factor) + 3.75 * exp(-twilight_offset * twilight_offset));
    float target_key = mix(-3.49, -4.6, night_factor);
    float target_ev = clamp(mix(prior_ev, target_key - trimmed_log_avg, 0.57), -0.75, 3.15);
    if (is_nether) {
        target_ev = clamp(mix(0.96, -4.40 - trimmed_log_avg, 0.40), -0.65, 3.48);
    } else if (is_end) {
        target_ev = clamp(mix(1.05, -4.85 - trimmed_log_avg, 0.20), 0.7, 1.96);
    }

    // Smoothly adapt exposure over time (faster when darkening than brightening; freeze during lightning flashes).
    float next_ev = target_ev;
    if (has_view_history() && length(camera_displacement()) < 12.0) {
        float prev_ev = exposure.x;
        float adapt_rate = target_ev > prev_ev ? 2.12 : 4.35;
        next_ev = lightningBoltPosition.w > 0.0 ? prev_ev : mix(target_ev, prev_ev, exp(-frameTime * adapt_rate));
    }
    exposure = vec4(next_ev, trimmed_log_avg, target_ev, frameTime);
}
