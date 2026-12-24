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
    float variance = estimate_variance(center, receiver.w);
    float observations = receiver.w * float(KV_DIFFUSE_SAMPLES);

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
            // The same small relative difference may be a resolved edge on
            // one wall and pure sampling error on another. Compare the two
            // means against their joint noise, independently of brightness.
            vec3 delta = sample_light.rgb - center.rgb;
            float distance_squared = dot(delta, delta);
            float noise = variance + sample_variance;
            float agreement = distance_squared > noise ? noise / distance_squared : 1.0;
            // Fractional history at a reveal can be much closer to one
            // sample than two. One sample cannot establish an edge.
            if (stride == 1) {
                float common_count = min(observations, metadata.w * float(KV_DIFFUSE_SAMPLES));
                agreement = mix(1.0, agreement, saturate(common_count - 1.0));
            }
            float spatial_weight = column != 0 && row != 0 ? 0.5 : 0.75;
            float weight = spatial_weight * support * mix(0.2, 1.0, pow(alignment, 6.0)) * agreement;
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
    // The spatially filtered estimate still has only one temporal
    // observation on disocclusion. Carry that error into the gather.
    if (stride == 4) result_variance += dot(result, result) / (observations * observations);
    if (stride == 1 && observations <= 1.0 && total <= 1.0)
        result_variance = -1.0;
    filtered_irradiance = vec4(result, result_variance);
}
