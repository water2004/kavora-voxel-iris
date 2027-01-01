#include "/lib/core/scene_depth.glsl"
#include "/lib/surface/vegetation.glsl"
#include "/program/light/irradiance_grid.glsl"
#include "/program/light/diffuse_history.glsl"

uniform sampler2D colortex3, colortex11, colortex12, colortex19, colortex20;

/* RENDERTARGETS: 19,20 */
layout(location = 0) out vec4 diffuse_history;
layout(location = 1) out vec4 receiver_history;

// The first spatial estimate is also the reference for history clipping.
// The outer taps have half weight to centre a four-pixel box on a texel.
// Average only rays from the same plane, before applying surface albedo.
struct IncidentEstimate {
    vec3 mean;
    vec3 mean_variance;
};

IncidentEstimate gather_incident(ivec2 pixel, ivec2 size, vec3 position, vec3 face) {
    float span = render_pixel_span(length(position));
    // This ray owns the receiver. Re-testing it against a quantized
    // plane can reject the only sample on a silhouette or grazing face.
    vec3 center = texelFetch(colortex11, pixel, 0).rgb;
    vec3 sum = center, squares = center * center;
    float weight_sum = 1.0, squared_weights = 1.0;
    for (int row = -2; row <= 2; ++row) {
        for (int column = -2; column <= 2; ++column) {
            if (column == 0 && row == 0) continue;
            ivec2 neighbor = pixel + ivec2(column, row);
            if (any(greaterThanEqual(uvec2(neighbor), uvec2(size)))) continue;
            vec4 plane = texelFetch(colortex12, neighbor, 0);
            float kernel = (abs(column) == 2 ? 0.5 : 1.0) * (abs(row) == 2 ? 0.5 : 1.0);
            float weight = kernel * plane_weight(plane, position, face, span);
            vec3 incident = texelFetch(colortex11, neighbor, 0).rgb;
            sum += weight * incident;
            squares += weight * incident * incident;
            weight_sum += weight;
            squared_weights += weight * weight;
        }
    }
    vec3 mean = sum / weight_sum;
    vec3 variance = max(vec3(0.0), squares / weight_sum - mean * mean);
    float effective_samples = weight_sum * weight_sum / squared_weights;
    return IncidentEstimate(mean, variance / max(1.0, effective_samples - 1.0));
}

// The mean and standard deviation refer to linear, unmodulated incident
// light. Only this first gather crosses the frame boundary. Coarser
// wavelet levels are for display and never feed back into the estimate.
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 size = textureSize(colortex11, 0);
    receiver_history = texelFetch(colortex12, pixel, 0);
    diffuse_history = vec4(0.0);
    if (receiver_history.w <= 0.0) return;
    ivec2 full_pixel = receiver_pixel(pixel, size);
    vec3 position = opaque_hit((vec2(full_pixel) + 0.5) * render_pixel_uv()).position;
    vec3 face = decode_octahedral(receiver_history.yz);
    IncidentEstimate current = gather_incident(pixel, size, position, face);
    float current_variance = luminance(current.mean_variance);
    diffuse_history = vec4(current.mean, sqrt(current_variance));

    vec4 surface = texelFetch(colortex3, full_pixel, 0);
    int material = unpack_surface_id(surface);
    // This history stores incident light at a world position, before
    // albedo. A pose change can move the skin across the same lit plane.
    // Test that plane below even when the model has no motion vectors.
    if (!temporal_sampling_enabled) return;
    vec3 previous_position = position + camera_displacement();
    if (is_foliage(material)) previous_position.xz += wind_displacement(surface);
    vec2 previous_uv;
    if (!previous_projection(previous_position, previous_uv)) return;

    // Reproject four taps independently. A bilinear depth lookup would
    // invent a plane in the gap between foreground and background.
    vec2 texel = irradiance_texel(previous_uv * render_extent(), size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float pixel_span = render_pixel_span(length(previous_position));
    float support = 0.0;
    float weighted_count = 0.0;
    vec3 previous_sum = vec3(0.0);
    float variance_sum = 0.0;
    for (int corner = 0; corner < 4; ++corner) {
        ivec2 offset = ivec2(corner & 1, corner >> 1);
        ivec2 neighbor = base + offset;
        if (any(greaterThanEqual(uvec2(neighbor), uvec2(size)))) continue;
        vec4 geometry = texelFetch(colortex20, neighbor, 0);
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(offset));
        float weight = axis_weight.x * axis_weight.y * plane_weight(geometry, previous_position, face, pixel_span);
        if (weight <= 0.0) continue;

        vec4 history = texelFetch(colortex19, neighbor, 0);
        support += weight;
        weighted_count += weight * geometry.w;
        previous_sum += weight * history.rgb;
        variance_sum += weight * geometry.w * history.a * history.a;
    }
    if (support <= 0.0) return;

    vec3 history_mean = previous_sum / support;
    float history_variance = variance_sum / support;
    // Rejected neighbours belong to other planes. They have no vote
    // in the age of this one. Below one average bilinear tap, fade out
    // the contribution so a sliver cannot inherit a full history.
    float history_count = weighted_count / max(support, 0.25);

    // The tile flags only schedule recomputation. Validate the old
    // lighting on this plane instead of resetting an entire tile.
    // Clip the RGB displacement along its original direction: a single
    // newly visible light must not independently clip three channels.
    float reuse = 1.0 - held_light_change(position);
    float previous_count = reuse * history_count;
    vec3 deviation = history_mean - current.mean;
    // Both estimates store a luminance-weighted sum of channel variances.
    // Use the same channel weights for the squared RGB residual.
    float combined_variance = current_variance + history_variance / max(history_count, 1.0);
    float error_squared = luminance(deviation * deviation) / max(1e-12, combined_variance);
    float confidence = inversesqrt(max(1.0, error_squared / 9.0));
    float count = min(16.0, 1.0 + previous_count * confidence);
    float previous_weight = confidence * (1.0 - 1.0 / count);
    vec3 mean = current.mean + previous_weight * deviation;
    float variance = mix(current_variance, history_variance, previous_weight);
    diffuse_history = vec4(mean, sqrt(variance / count));
    receiver_history.w = count;
}
