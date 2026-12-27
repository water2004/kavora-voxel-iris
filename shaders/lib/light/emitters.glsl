#include "/lib/light/lamp_visibility.glsl"
#include "/lib/light/lamp_cluster.glsl"
#include "/lib/light/crowding.glsl"

// Partial coverage needs sampling only when the aperture cannot be resolved
// analytically. A specular highlight can dominate even on a dark conductor.
float aperture_budget(vec3 unoccluded, float background, float field_radiance) {
    if (!temporal_sampling_enabled) return float(LAMP_SAMPLES);

    float signal = peak(unoccluded * KV_LAMPS);
    float contrast = signal / (signal + background);
    float samples = mix(5.0, float(LAMP_SAMPLES), smoothstep(0.0, 1.0, contrast));

    // Keep at least one ray. Spend the full budget when this lamp can
    // change the directional field by one sample or more.
    float share = signal / max(1e-8, signal + field_radiance);
    return mix(1.0, samples, smoothstep(0.0, 1.0, share * samples));
}

vec3 shade_near_lamps(vec3 receiver_position, ivec3 owner, vec3 surface_normal, vec3 cached_diffuse,
                      LampFootprint footprint, Highlight specular_lobe, vec3 albedo, float background,
                      out vec3 specular) {
    specular = vec3(0.0);
    int tile = receiver_tile_index(receiver_position);
    ivec3 receiver = ivec3(floor(receiver_position));
    LampCursor cursor = begin_lamps(receiver, tile);
    if (cursor.source_count == 0) return cached_diffuse;
    LampCandidates candidates = select_lamps(cursor, surface_normal);

    float isolated = isolated_share(tile, receiver_position);
    vec3 diffuse_light = cached_diffuse * (1.0 - isolated);
    float field_radiance = peak(albedo * diffuse_light * KV_LAMPS);
    ivec3 cell;
    uint lamp_bit;
    BlockLamp lamp;
    DiffuseSupport support;
    lamp.parts = 0u;
    // Drain each source before advancing the cell cursor. Visibility bits
    // index blocks, so additional faces never shift the next lamp's bit.
    for (;;) {
        if (lamp.parts == 0u) {
            int ordinal;
            if (!next_candidate(candidates, cursor, cell, ordinal)) break;
            lamp_bit = beam_bit(ordinal);
            if (cell == owner || (candidates.visibility.opaque & lamp_bit) != 0u) continue;
            PreparedLamp record = prepared_lamp(cell);
            lamp = record.source;
            support = record.support;
        }
        LampGeometry shape = take_lamp_part(lamp);
        vec3 to_light = vec3(cell) + shape.center - receiver_position;
        float distance_squared = dot(to_light, to_light);
        vec3 light_direction = to_light * inversesqrt(max(0.0001, distance_squared));
        float light_cosine = dot(surface_normal, light_direction);
        if (light_cosine <= minimum_lamp_cosine) continue;
        float intensity = lamp_intensity(lamp.level, distance_squared, shape.radius);
        if (intensity <= 0.0) continue;
        float diffuse_share = 1.0;
        if (isolated < 1.0) {
            diffuse_share = mix(near_diffuse_share(footprint, cell, support), 1.0, isolated);
        }
        float specular_share = mix(near_lamp_weight(distance_squared), 1.0, isolated);
        if (diffuse_share <= 0.0 && (specular_lobe.alpha2 <= 0.0 || specular_share <= 0.0)) continue;
        vec3 incoming = lamp.tint * intensity;
        vec3 highlight = vec3(0.0);
        if (specular_share > 0.0 && specular_lobe.alpha2 > 0.0) {
            float radius_squared = shape.radius * shape.radius;
            float angular_radius_squared = radius_squared / (distance_squared + radius_squared);
            highlight = max(0.0, dot(specular_lobe.normal, light_direction))
                        * ggx(specular_lobe, light_direction, angular_radius_squared);
        }
        // Sharp highlights retain their own range even when this lamp's
        // diffuse term has been integrated entirely into the field.
        highlight *= specular_share;
        if (diffuse_share <= 0.0 && peak(highlight) <= 0.0) continue;
        if (cell != receiver && (candidates.visibility.clear_path & lamp_bit) == 0u) {
            vec3 unoccluded = (light_cosine * diffuse_share * albedo + highlight) * incoming;
            float samples = aperture_budget(unoccluded, background, field_radiance);
            incoming *= lamp_visibility(receiver_position, to_light, cell, shape, samples);
        }
        if (diffuse_share > 0.0) diffuse_light += incoming * (light_cosine * diffuse_share);
        specular += incoming * highlight;
    }
    return diffuse_light;
}
