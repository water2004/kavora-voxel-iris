#include "/program/light/irradiance_grid.glsl"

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

// RGB stores irradiance before the receiver albedo. Alpha stores E[Y²],
// so the first moment is simply luminance(RGB), even after weighted filtering.
vec4 accumulate_irradiance(vec3 position, vec3 normal, int material_id, vec4 current, out float history_length) {
    history_length = 1.0;
    vec3 previous_position = position + camera_displacement();
    vec2 history_uv;
    if (!previous_projection(previous_position, history_uv)) return current;

    ivec2 size = textureSize(colortex20, 0);
    vec2 texel = irradiance_texel(history_uv, size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float expected_range = length(previous_position);
    float tolerance = 0.06 + 4.0 * render_pixel_span(expected_range);
    vec4 history_sum = vec4(0.0);
    float count_sum = 0.0;
    float weight_sum = 0.0;
    for (int corner = 0; corner < 4; ++corner) {
        ivec2 offset = ivec2(corner & 1, corner >> 1);
        ivec2 pixel = base + offset;
        if (any(greaterThanEqual(uvec2(pixel), uvec2(size)))) continue;
        vec4 previous = texelFetch(colortex20, pixel, 0);
        float distance_error = abs(previous.x - expected_range);
        if (previous.w <= 0.0 || distance_error >= tolerance) continue;
        float alignment = dot(octDecode(previous.yz), normal);
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(offset));
        float weight = axis_weight.x * axis_weight.y * smoothstep(0.6, 0.95, alignment)
                       * (1.0 - distance_error / tolerance);
        count_sum += previous.w * weight;
        history_sum += texelFetch(colortex19, pixel, 0) * weight;
        weight_sum += weight;
    }
    if (weight_sum < 0.05) return current;

    // The voxel revision follows edits, not camera movement. Animated models
    // have no per-object motion here, so keep their history short.
    ivec3 cell = ivec3(floor(cellSpace(position)));
    bool edited = brick_was_edited(cell);
    float limit = edited || material_id == MAT_ENTITY ? 4.0 : (isFoliage(material_id) ? 10.0 : 24.0);
    history_length = min(limit, count_sum / weight_sum + 1.0);
    return mix(history_sum / weight_sum, current, 1.0 / history_length);
}
