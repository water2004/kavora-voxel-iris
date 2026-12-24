#include "/lib/core/scene_depth.glsl"
#include "/program/light/irradiance_grid.glsl"

uniform sampler2D colortex20, colortex1;
uniform sampler2D IRRADIANCE_INPUT;
layout(location = 0) out vec4 filtered_irradiance;

// First pass receives E[dot(RGB, RGB)]. Later passes receive variance of the estimate.
// A single new sample has no temporal variance yet, so the first stencil
// also measures spatial variance among the compatible receivers.
float estimate_variance(vec4 light, float age) {
    if (stride > 1) return light.a;
    float variance = max(0.0, light.a - dot(light.rgb, light.rgb));
    return variance / max(1.0, age * float(KV_DIFFUSE_SAMPLES) - 1.0);
}

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 size = textureSize(colortex20, 0);
    vec4 receiver = texelFetch(colortex20, pixel, 0);
    filtered_irradiance = vec4(0.0);
    if (receiver.w <= 0.0) return;
    ivec2 full_pixel = receiver_pixel(pixel, size);
    vec3 position = opaque_hit((vec2(full_pixel) + 0.5) * pixelSize()).position;
    float pixel_span = render_pixel_span(length(position));
    vec3 face = octDecode(receiver.yz);
    vec3 normal = octDecode(texelFetch(colortex1, full_pixel, 0).xy);

    vec4 center = texelFetch(IRRADIANCE_INPUT, pixel, 0);
    if (stride > 1 && center.a < 0.0) {
        filtered_irradiance = center;
        return;
    }
    float magnitude = length(center.rgb);
    float variance = estimate_variance(center, receiver.w);
    float uncertainty = sqrt(variance) / max(magnitude, 0.001);
    float young = 1.0 - smoothstep(1.0, 8.0, receiver.w);
    // As the footprint grows, leave resolved detail alone.
    float filter_strength = stride == 1 ? 1.0 : max(young, smoothstep(0.025, 0.15, uncertainty));
    filtered_irradiance = vec4(center.rgb, variance);
    if (filter_strength <= 0.0) return;

    vec3 sum = center.rgb;
    float total = 1.0;
    float variance_sum = variance;
    float weight_squared = 1.0;
    float second_moment = dot(center.rgb, center.rgb);
    for (int row = -1; row <= 1; ++row) {
        for (int column = -1; column <= 1; ++column) {
            if (column == 0 && row == 0) continue;
            ivec2 neighbor = pixel + stride * ivec2(column, row);
            if (any(greaterThanEqual(uvec2(neighbor), uvec2(size)))) continue;
            vec4 metadata = texelFetch(colortex20, neighbor, 0);
            float support = plane_weight(metadata, position, face, pixel_span);
            if (support <= 0.0) continue;
            vec3 neighbor_normal = octDecode(texelFetch(colortex1, receiver_pixel(neighbor, size), 0).xy);
            float alignment = max(0.0, dot(neighbor_normal, normal));
            vec4 sample_light = texelFetch(IRRADIANCE_INPUT, neighbor, 0);
            if (stride > 1 && sample_light.a < 0.0) continue;
            float sample_variance = estimate_variance(sample_light, metadata.w);
            // A bright, uncertain tap must be able to share energy in both
            // directions. A threshold based on the dark centre alone rejects it.
            float tolerance = 0.001 + 0.08 * (magnitude + length(sample_light.rgb))
                              + 3.0 * sqrt(variance + sample_variance);
            float confidence = smoothstep(1.0, 6.0, min(receiver.w, metadata.w));
            float contrast = length(sample_light.rgb - center.rgb) / tolerance;
            float spatial_weight = column != 0 && row != 0 ? 0.5 : 0.75;
            float weight = spatial_weight * support * filter_strength * mix(0.2, 1.0, pow(alignment, 6.0))
                           * exp(-confidence * contrast);
            sum += sample_light.rgb * weight;
            variance_sum += sample_variance * weight * weight;
            weight_squared += weight * weight;
            second_moment += dot(sample_light.rgb, sample_light.rgb) * weight;
            total += weight;
        }
    }
    vec3 result = sum / total;
    float result_variance = variance_sum / (total * total);
    // Later stencils overlap. Treat the measured spread of their means
    // as additional evidence rather than assuming 9 independent histories
    // at every pass. The effective count uses the actual plane weights.
    float spread = max(0.0, second_moment / total - dot(result, result));
    float effective_count = total * total / weight_squared;
    float spatial_error = spread / max(1.0, effective_count - 1.0);
    result_variance = max(result_variance, spatial_error);
    if (stride == 1 && receiver.w * float(KV_DIFFUSE_SAMPLES) <= 1.0 && total <= 1.0)
        result_variance = -1.0;
    filtered_irradiance = vec4(result, result_variance);
}
