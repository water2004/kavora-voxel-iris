#include "/lib/core/bindings.glsl"
#include "/lib/sky/lightning.glsl"
#include "/lib/core/frame_history.glsl"
#include "/lib/post/local_exposure.glsl"
#include "/lib/post/resolved.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(1, 1, 1);

// The meter owns the first vec4. The optical LUT starts immediately after
// it. Store the adapted gain in stops so one extra stop doubles exposure.
layout(std430, binding = KV_BIND_METER) buffer Meter {
    vec4 exposure; // adapted EV, mean log2 luminance, target EV, frame seconds
};

// One workgroup visits a 16 by 9 array of tiles in row order. Each lane
// owns the same pixel in every tile, covering 128 by 72 sample centers.
const ivec2 meter_tile_size = ivec2(gl_WorkGroupSize.xy);
const ivec2 meter_tiles = ivec2(16, 9);
const ivec2 meter_grid = meter_tile_size * meter_tiles;
const int samples_per_lane = meter_tiles.x * meter_tiles.y;
const float meter_samples = float(meter_grid.x * meter_grid.y);

// Each lane clears one bin. Map log2 luminance to quarter-stop bins and
// convert each bin back at its center when computing the trimmed mean.
const int histogram_bin_count = meter_tile_size.x * meter_tile_size.y;
const float first_bin_ev = -12.0;
const float bins_per_stop = 4.0;
const float stops_per_bin = 1.0 / bins_per_stop;
shared uint histogram_bins[histogram_bin_count];

// Trim equally from both tails, keeping partial bins at either percentile.
const int trim_percent = 12;
const float lower_quantile = float(trim_percent) / 100.0;
const float upper_quantile = float(100 - trim_percent) / 100.0;
const float retained_fraction = float(100 - 2 * trim_percent) / 100.0;

float trimmed_log_luminance() {
    float cdf = 0.0;
    float weighted_sum = 0.0;
    for (int bin_index = 0; bin_index < histogram_bin_count; ++bin_index) {
        float bin_fraction = float(histogram_bins[bin_index]) / meter_samples;
        float kept = max(0.0, min(cdf + bin_fraction, upper_quantile) - max(cdf, lower_quantile));
        float center_ev = (float(bin_index) + 0.5) * stops_per_bin + first_bin_ev;
        weighted_sum += kept * center_ev;
        cdf += bin_fraction;
    }
    return weighted_sum / retained_fraction;
}

// Blend the sky prior with the gain needed to bring this scene to its key.
// This target excludes the user's exposure compensation, applied in final.fsh.
float target_exposure_ev(float mean_log_luminance) {
    float sun_height = world_sun_direction().y;
    float night_factor = 1.0 - smoothstep(-0.19, 0.04, sun_height);
    float twilight_offset = (sun_height + 0.018) / (sun_height < -0.018 ? 0.063 : 0.119);
    float prior_ev = log2(mix(0.87, 1.45, night_factor) + 3.75 * exp(-twilight_offset * twilight_offset));
    float target_key = mix(-3.49, -4.6, night_factor);
    float target_ev = clamp(mix(prior_ev, target_key - mean_log_luminance, 0.57), -0.75, 3.15);
    if (is_nether) {
        target_ev = clamp(mix(0.96, -4.40 - mean_log_luminance, 0.40), -0.65, 3.48);
    } else if (is_end) {
        target_ev = clamp(mix(1.05, -4.85 - mean_log_luminance, 0.20), 0.7, 1.96);
    }
    return target_ev;
}

void main() {
    uint lane = gl_LocalInvocationIndex;
    if (!camera_ready()) {
        if (lane == 0u) exposure = vec4(0.0);
        return;
    }
    histogram_bins[lane] = 0u;
    barrier();

    for (int index = 0; index < samples_per_lane; ++index) {
        ivec2 tile = ivec2(index % meter_tiles.x, index / meter_tiles.x);
        ivec2 pixel = ivec2(gl_LocalInvocationID.xy) + meter_tile_size * tile;
        vec2 sample_uv = (vec2(pixel) + 0.5) / vec2(meter_grid);
        float sample_luma = luminance(resolved_radiance(sample_uv));
        float sample_ev = log2(max(exposure_luminance_floor, sample_luma));
        float bin_index = clamp((sample_ev - first_bin_ev) * bins_per_stop, 0.0, float(histogram_bin_count - 1));
        atomicAdd(histogram_bins[uint(bin_index)], 1u);
    }
    barrier();
    if (lane != 0u) return;

    float mean_log_luminance = trimmed_log_luminance();
    float target_ev = target_exposure_ev(mean_log_luminance);

    // Start at the target after a camera cut. Otherwise darken faster than
    // we brighten, holding the previous gain for the duration of a flash.
    float next_ev = target_ev;
    if (has_view_history() && length(camera_displacement()) < camera_cut_distance) {
        float prev_ev = exposure.x;
        float adapt_rate = target_ev > prev_ev ? 2.12 : 4.35;
        next_ev = flash_active() ? prev_ev : mix(target_ev, prev_ev, exp(-frameTime * adapt_rate));
    }
    exposure = vec4(next_ev, mean_log_luminance, target_ev, frameTime);
}
