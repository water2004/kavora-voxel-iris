#include "/program/light/irradiance_grid.glsl"
#include "/lib/light/history.glsl"

// Both the hit and the receiver are stored on last frame's jittered grid.
bool previous_projection(vec3 previous_position, out vec2 previous_uv) {
    if (frameCounter <= 1) return false;
    vec4 previous_viewport = light_viewport[1 - (frameCounter & 1)];
    if (previous_viewport.zw != renderSize()) return false;
    vec4 clip = gbufferPreviousProjection * (gbufferPreviousModelView * vec4(previous_position, 1.0));
    if (clip.w <= 0.0) return false;
    previous_uv = clip.xy * (0.5 / clip.w) + 0.5 + previous_viewport.xy;
    return all(lessThan(abs(previous_uv - 0.5), vec2(0.5)));
}

// An incoming strip can border a fully converged surface. Over the
// distance swept this frame, ramp in the previous viewport's support.
// Use the entering edge only. A stationary view retains its full history.
float incoming_support(vec2 current_uv, vec2 previous_uv) {
    vec2 previous_jitter = light_viewport[1 - (frameCounter & 1)].xy;
    vec2 displacement = (previous_uv - previous_jitter) - (current_uv - currentJitter());
    vec2 margin = mix(1.0 - previous_uv, previous_uv, lessThan(displacement, vec2(0.0)));
    vec2 support = smoothstep(vec2(0.0), max(abs(displacement), 0.5 * pixelSize()), margin);
    return support.x * support.y;
}

// Only unfiltered irradiance and E[dot(RGB, RGB)] survive the frame. Spatial taps
// estimate the displayed light without feeding a blur back into history.
vec4 accumulate_irradiance(vec2 receiver_uv, vec3 position, vec3 face, int material_id, vec4 current,
                           out float history_length) {
    history_length = 1.0;
    float change = lighting_change(position, face);
    if (change >= 1.0) return current;
    vec3 previous_position = position + camera_displacement();
    vec2 history_uv;
    if (!previous_projection(previous_position, history_uv)) return current;

    ivec2 size = textureSize(colortex20, 0);
    vec2 texel = irradiance_texel(history_uv, size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float span = render_pixel_span(length(previous_position));
    vec4 history_sum = vec4(0.0);
    float count_sum = 0.0;
    float weight_sum = 0.0;
    for (int corner = 0; corner < 4; ++corner) {
        ivec2 offset = ivec2(corner & 1, corner >> 1);
        ivec2 pixel = base + offset;
        if (any(greaterThanEqual(uvec2(pixel), uvec2(size)))) continue;
        vec4 previous = texelFetch(colortex20, pixel, 0);
        float support = plane_weight(previous, previous_position, face, span);
        if (support <= 0.0) continue;
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(offset));
        float weight = axis_weight.x * axis_weight.y * support;
        count_sum += previous.w * weight;
        history_sum += texelFetch(colortex19, pixel, 0) * weight;
        weight_sum += weight;
    }
    if (weight_sum < 0.05) return current;

    // The voxel revision follows edits, not camera movement. Animated models
    // have no per-object motion here, so keep their history short.
    ivec3 owner = ivec3(floor(cellSpace(position) - face * 0.026));
    bool edited = brick_was_edited(owner);
    float limit = edited || material_id == MAT_ENTITY ? 4.0 : (isFoliage(material_id) ? 10.0 : 24.0);
    float retained = count_sum / weight_sum * smoothstep(0.0, 0.5, weight_sum);
    float support = incoming_support(receiver_uv, history_uv);
    history_length = min(limit, (1.0 - change) * retained * support + 1.0);
    return mix(history_sum / weight_sum, current, 1.0 / history_length);
}
