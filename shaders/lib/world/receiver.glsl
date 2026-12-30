// A one-pixel footprint can span many blocks along a grazing surface.
// Compare distance to the receiver plane when both hits agree on that
// plane. Without a known face, use point distance as for a screen ray.
float receiver_support(SceneHit surface, ivec2 pixel, vec3 hit_position, vec3 face, float pixel_span,
                       out bool actor) {
    actor = false;
    vec3 offset = surface.position - hit_position;
    if (surface.near_depth < 1.0) {
        vec4 metadata = texelFetch(colortex3, pixel, 0);
        int material = unpack_surface_id(metadata);
        if (material == MAT_HAND) return 0.0;
        actor = material == MAT_ENTITY;
        if (dot(octDecode(metadata.xy), face) > 0.999) {
            float plane_error = abs(dot(offset, face));
            return 1.0 - smoothstep(0.125, 0.5, plane_error / pixel_span);
        }
    }
    return 1.0 - smoothstep(1.0, 2.0, length(offset) / pixel_span);
}

// Alpha measures bilinear support. Never borrow foreground color from
// across an occlusion or a missing depth sample.
vec4 screen_hit_radiance(vec3 hit_position, vec3 face, sampler2D image, out bool actor) {
    actor = false;
    vec3 projected_hit = toScreen(hit_position);
    if (projected_hit.z <= 0.0 || any(greaterThanEqual(abs(projected_hit.xy - 0.5), vec2(0.5)))) return vec4(0.0);
    vec2 pixel = projected_hit.xy / pixelSize() - 0.5;
    ivec2 base_pixel = ivec2(floor(pixel));
    vec2 fraction = fract(pixel);
    float pixel_span = max(1e-6, render_pixel_span(length(hit_position)));
    vec4 radiance_and_weight = vec4(0.0);
    for (int corner = 0; corner < 4; corner++) {
        ivec2 corner_offset = ivec2(corner & 1, corner >> 1);
        ivec2 sample_pixel = base_pixel + corner_offset;
        if (any(greaterThanEqual(uvec2(sample_pixel), uvec2(renderSize())))) continue;
        SceneHit surface = opaque_hit((vec2(sample_pixel) + 0.5) * pixelSize());
        if (!surface.found) continue;
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(corner_offset));
        bool sample_actor;
        float support = receiver_support(surface, sample_pixel, hit_position, face, pixel_span, sample_actor);
        float sample_weight = axis_weight.x * axis_weight.y * support;
        if (sample_weight <= 0.0) continue;
        actor = actor || sample_actor;
        radiance_and_weight += sample_weight * vec4(texelFetch(image, sample_pixel, 0).rgb, 1.0);
    }
    return vec4(radiance_and_weight.rgb / max(radiance_and_weight.a, 1e-6),
                min(1.0, radiance_and_weight.a) * screen_edge_support(projected_hit.xy));
}

vec4 screen_hit_radiance(vec3 hit_position, vec3 face, sampler2D image) {
    bool actor;
    return screen_hit_radiance(hit_position, face, image, actor);
}
