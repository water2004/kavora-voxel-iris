#include "/lib/core/scene_depth.glsl"
#include "/program/light/irradiance_grid.glsl"

uniform sampler2D colortex20;
uniform sampler2D IRRADIANCE_INPUT;
layout(location = 0) out vec4 filtered_irradiance;

// Edge-avoiding a-trous wavelet reconstruction. The cubic B-spline
// weights are separable before applying the plane and radiance tests.
// Propagate the variance of the weighted mean to the next level.
const float kernel[3] = float[3](1.0, 2.0 / 3.0, 1.0 / 6.0);

// Smooth the noise estimate before using it to detect lighting edges.
// A single rare hit surrounded by zero-variance taps otherwise survives
// as a bright dot. The guide never mixes RGB across a silhouette.
float guide_variance(ivec2 pixel, ivec2 size) {
    float variance = 0.0;
    for (int row = -1; row <= 1; ++row) {
        for (int column = -1; column <= 1; ++column) {
            ivec2 tap = clamp(pixel + ivec2(column, row), ivec2(0), size - 1);
            float sigma = texelFetch(IRRADIANCE_INPUT, tap, 0).a;
            float weight = (row == 0 ? 0.5 : 0.25) * (column == 0 ? 0.5 : 0.25);
            variance += weight * sigma * sigma;
        }
    }
    return variance;
}

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 size = textureSize(colortex20, 0);
    vec4 receiver = texelFetch(colortex20, pixel, 0);
    filtered_irradiance = vec4(0.0);
    if (receiver.w <= 0.0) return;
    ivec2 full_pixel = receiver_pixel(pixel, size);
    vec3 position = opaque_hit((vec2(full_pixel) + 0.5) * render_pixel_uv()).position;
    float pixel_span = render_pixel_span(length(position));
    vec3 face = decode_octahedral(receiver.yz);
    vec4 center = texelFetch(IRRADIANCE_INPUT, pixel, 0);

    float local_variance = guide_variance(pixel, size);
    float weight_sum = 1.0;
    vec3 color_sum = center.rgb;
    float variance_sum = center.a * center.a;
    for (int row = -2; row <= 2; ++row) {
        for (int column = -2; column <= 2; ++column) {
            if (column == 0 && row == 0) continue;
            ivec2 neighbor = pixel + stride * ivec2(column, row);
            if (any(greaterThanEqual(uvec2(neighbor), uvec2(size)))) continue;
            vec4 metadata = texelFetch(colortex20, neighbor, 0);
            float support = plane_weight(metadata, position, face, pixel_span);
            if (support <= 0.0) continue;
            vec4 estimate = texelFetch(IRRADIANCE_INPUT, neighbor, 0);
            float difference = abs(luminance(estimate.rgb - center.rgb));
            // With very little history, geometry is a better edge guide
            // than a difference between two noisy estimates.
            float evidence = smoothstep(1.0, 4.0, min(receiver.w, metadata.w));
            float uncertainty = sqrt(local_variance + estimate.a * estimate.a);
            float agreement = exp(-evidence * difference / max(4.0 * uncertainty, 1e-6));
            float weight = kernel[abs(column)] * kernel[abs(row)] * support * agreement;
            weight_sum += weight;
            color_sum += weight * estimate.rgb;
            variance_sum += weight * weight * estimate.a * estimate.a;
        }
    }
    vec3 mean = color_sum / weight_sum;
    float variance = variance_sum / (weight_sum * weight_sum);
    filtered_irradiance = vec4(mean, sqrt(variance));
}
