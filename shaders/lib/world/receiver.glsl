// A one-pixel footprint can span many blocks along a grazing surface.
// Compare distance to the receiver plane when both hits agree on that
// plane. Without a known face, use point distance as for a screen ray.
float receiver_support(SceneHit surface, ivec2 pixel, vec3 hit_position, vec3 face, float pixel_span) {
    vec3 offset = surface.position - hit_position;
    if (surface.near_depth < 1.0) {
        vec4 metadata = texelFetch(colortex3, pixel, 0);
        int material = unpack_surface_id(metadata);
        if (material == MAT_HAND) return 0.0;
        if (dot(decode_octahedral(metadata.xy), face) > 0.999) {
            float plane_error = abs(dot(offset, face));
            return 1.0 - smoothstep(0.125, 0.5, plane_error / pixel_span);
        }
    }
    return 1.0 - smoothstep(1.0, 2.0, length(offset) / pixel_span);
}

// Motion follows the same taps as transmitted light. The pixel directly
// behind the interface can belong to a different object.
struct ReceiverSample {
    vec3 radiance;
    vec4 motion;
    float screen_weight;
};

ReceiverSample screen_receiver(vec3 hit_position, vec3 face) {
    ReceiverSample result = ReceiverSample(vec3(0.0), static_receiver, 0.0);
    vec3 projected_hit = project_to_screen(hit_position);
    if (projected_hit.z <= 0.0 || any(greaterThanEqual(abs(projected_hit.xy - 0.5), vec2(0.5)))) return result;
    vec2 pixel = projected_hit.xy / render_pixel_uv() - 0.5;
    ivec2 base_pixel = ivec2(floor(pixel));
    vec2 fraction = fract(pixel);
    float pixel_span = max(1e-6, render_pixel_span(length(hit_position)));
    for (int corner = 0; corner < 4; corner++) {
        ivec2 corner_offset = ivec2(corner & 1, corner >> 1);
        ivec2 sample_pixel = base_pixel + corner_offset;
        if (any(greaterThanEqual(uvec2(sample_pixel), uvec2(render_extent())))) continue;
        SceneHit surface = opaque_hit((vec2(sample_pixel) + 0.5) * render_pixel_uv());
        if (!surface.found) continue;
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(corner_offset));
        float support = receiver_support(surface, sample_pixel, hit_position, face, pixel_span);
        float sample_weight = axis_weight.x * axis_weight.y * support;
        if (sample_weight <= 0.0) continue;
        float total_weight = result.screen_weight + sample_weight;
        result.motion = combine_receivers(result.motion, texelFetch(colortex23, sample_pixel, 0),
                                          sample_weight / total_weight);
        result.radiance += sample_weight * texelFetch(colortex0, sample_pixel, 0).rgb;
        result.screen_weight = total_weight;
    }
    result.radiance /= max(result.screen_weight, 1e-6);
    result.screen_weight = min(1.0, result.screen_weight) * screen_edge_support(projected_hit.xy);
    return result;
}

// Only a world hit supplies the material and face needed to fill samples
// outside the viewport or across a depth discontinuity.
void shade_missing_receiver(inout ReceiverSample result, OpticalHit hit, vec3 direction, WaterColumn medium) {
    if (result.screen_weight >= 0.999) return;
    Shading world = shade_hit(hit, direction, medium, transmitted_view);
    vec4 motion = receiver_motion(cell_material(hit.cell.x), vec2(0.0), world.light_change);
    result.radiance = mix(world.camera, result.radiance, result.screen_weight);
    result.motion = combine_receivers(motion, result.motion, result.screen_weight);
}
