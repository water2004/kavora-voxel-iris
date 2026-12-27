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

vec3 localRadiance(vec3 receiver_position, ivec3 owner, vec3 surface_normal, vec3 cached_diffuse,
                   LampFootprint footprint, Highlight specular_lobe, vec3 diffuse, float background,
                   out vec3 specular) {
    specular = vec3(0.0);
    int tile = receiver_tile_index(receiver_position);
    int count = int(lamp_tiles[tile].source_count);
    if (count == 0) return cached_diffuse;
    ivec3 receiver = ivec3(floor(receiver_position));
    bool dense = count > sparse_lamp_capacity;
    float isolated = isolated_share(tile, receiver_position);
    vec3 sum = cached_diffuse * (1.0 - isolated);
    float field_radiance = peak(diffuse * sum * KV_LAMPS);
    LampCursor cursor = begin_lamps(tile, count);
    BeamMasks visibility = BeamMasks(0u, 0u);
    ivec3 probe_cell = receiver - gridBase();
    int cluster = -1;
    uvec2 candidates = uvec2(0);
    if (inGrid(probe_cell)) {
        int index = gridIndex(probe_cell);
        visibility = read_beam_masks(index, dense);
        if (dense) {
            int address = cluster_base(index);
            uvec2 all_lamps = probeData[address];
            if ((all_lamps.x | all_lamps.y) != 0u) {
                cluster = address;
                candidates = cluster_mask(cluster, surface_normal, all_lamps);
                candidates.x &= ~visibility.opaque;
            }
        }
    }
    ivec3 cell;
    uint lamp_bit;
    BlockLamp lamp;
    DiffuseSupport support;
    lamp.parts = 0u;
    // Drain each source before advancing the cell cursor. Visibility bits
    // index blocks, so additional faces never shift the next lamp's bit.
    for (;;) {
        if (lamp.parts == 0u) {
            if (cluster >= 0) {
                if ((candidates.x | candidates.y) == 0u) break;
                int ordinal = take_first_bit(candidates);
                lamp_bit = beam_bit(ordinal);
                cell = cluster_source(cluster, receiver, ordinal);
            } else {
                if (!next_lamp(cursor, tile, count, receiver, cell, lamp_bit)) break;
                if ((visibility.opaque & lamp_bit) != 0u) continue;
            }
            if (cell == owner) continue;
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
        float intensity = lampIntensity(lamp.level, distance_squared, shape.radius);
        if (intensity <= 0.0) continue;
        float projection = 1.0;
        if (isolated < 1.0) {
            projection = mix(near_diffuse_share(footprint, cell, support), 1.0, isolated);
        }
        float gloss_weight = mix(nearLampWeight(distance_squared), 1.0, isolated);
        if (projection <= 0.0 && (specular_lobe.alpha2 <= 0.0 || gloss_weight <= 0.0)) continue;
        vec3 source = lamp.tint * intensity;
        vec3 highlight = vec3(0.0);
        if (gloss_weight > 0.0 && specular_lobe.alpha2 > 0.0) {
            float radius_squared = shape.radius * shape.radius;
            float angular_radius_squared = radius_squared / (distance_squared + radius_squared);
            highlight = max(0.0, dot(specular_lobe.normal, light_direction))
                        * ggx(specular_lobe, light_direction, angular_radius_squared);
        }
        // Sharp highlights retain their own range even when this lamp's
        // diffuse term has been integrated entirely into the field.
        highlight *= gloss_weight;
        if (projection <= 0.0 && peak(highlight) <= 0.0) continue;
        if (cell != receiver && (visibility.clear_path & lamp_bit) == 0u) {
            vec3 unoccluded = (light_cosine * projection * diffuse + highlight) * source;
            float samples = aperture_budget(unoccluded, background, field_radiance);
            source *= lamp_visibility(receiver_position, to_light, cell, shape, samples);
        }
        if (projection > 0.0) sum += source * (light_cosine * projection);
        specular += source * highlight;
    }
    return sum;
}
