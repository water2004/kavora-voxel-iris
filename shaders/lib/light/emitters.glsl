#include "/lib/light/screen_trace.glsl"

// A common pixel phase would move every partly occluded lamp in lockstep.
// Anchor each aperture pattern to its emitter, including across grid scrolls.
vec2 aperture_phase(ivec3 cell) {
    uint slot = uint(world_slot_index(cell));
    uvec2 scrambled = (slot + 1u) * uvec2(0x9e3779b9u, 0x85ebca6bu);
    scrambled ^= scrambled >> 16u;
    return (vec2(scrambled >> 9u) + 0.5) * (1.0 / 8388608.0);
}

const int LAMP_SAMPLES = 13;

// A box can present up to three faces to the receiver. Choose a face by
// projected area, then sample its interior. The visible domain no longer
// rotates by 90 degrees when the dominant component of the ray changes.
vec3 visible_faces(vec3 to_light) {
    vec3 projected = max(abs(to_light) - 0.5, vec3(0.0));
    return projected / max(1e-8, dot(projected, vec3(1.0)));
}

vec3 face_delta(vec3 to_light, int axis) {
    to_light[axis] -= sign(to_light[axis]) * 0.5;
    return to_light;
}

// Fade only the outer part of each light before crossing a crowded tile.
// Close emitters keep the same receiver-space evaluation at every density.
float crowdCoverage(int tile, vec3 receiver_position, int budget) {
    uint mask = lights[tile + 1];
    if (mask == 0u) return 0.0;
    if (lights[tile] > uint(budget)) return 1.0;
    vec3 tile_offset = fract(receiver_position * 0.125) * 8.0 - 4.0;
    float weight = 0.0;
    while (mask != 0u) {
        int neighbor_index = findLSB(mask);
        mask &= mask - 1u;
        vec3 neighbor_offset = vec3(neighbor_index % 3, (neighbor_index / 9) % 3, (neighbor_index / 3) % 3) - 1.0;
        vec3 distance_to_tile = max(abs(tile_offset - 8.0 * neighbor_offset) - 4.0, vec3(0.0));
        float distance_squared = dot(distance_to_tile, distance_to_tile);
        if (distance_squared >= 25.0) continue;
        int other = lightTile(receiver_position + 8.0 * neighbor_offset);
        float density = smoothstep(0.5 * float(budget), float(budget + 1), float(lights[other]));
        weight = max(weight, density * (1.0 - smoothstep(0.0, 25.0, distance_squared)));
    }
    return weight;
}

#include "/lib/light/area_visibility.glsl"

// Detailed geometry needs finite ray segments. Distribute the budget by
// projected area without changing the phase when the camera moves.
vec3 sampled_face(vec3 receiver, vec3 to_face, int axis, ivec3 cell, float samples) {
    float radius = emitterRadius(KV_SOLID);
    vec2 shift = aperture_phase(cell);
    vec3 face_sum = vec3(0.0);
    for (int index = 0; index < int(ceil(samples)); ++index) {
        float weight = min(1.0, samples - float(index));
        vec2 point = vec2((float(index) + shift.x * weight) / samples,
                          fract(shift.y + float(index) * 0.61803399));
        vec3 ray = to_face;
        ray[(axis + 1) % 3] += radius * (2.0 * point.x - 1.0);
        ray[(axis + 2) % 3] += radius * (2.0 * point.y - 1.0);
        face_sum += weight * lampSegment(receiver, ray, cell);
    }
    return face_sum / samples;
}

vec3 box_transmission(vec3 receiver, vec3 to_light, ivec3 cell, int list_base, ivec2 range, float budget) {
    vec3 faces = visible_faces(to_light);
    vec3 total = vec3(0.0);
    bool detailed = false;
    for (int axis = 0; axis < 3; ++axis) {
        if (faces[axis] <= 0.0) continue;
        ivec3 outside = cell;
        outside[axis] -= int(sign(to_light[axis]));
        if (kind_at(outside) == KV_SOLID) continue;

        vec3 to_face = face_delta(to_light, axis);
        FaceVisibility face = FaceVisibility(vec4(0.0), vec4(0.0), mat4x3(0.0));
        if (!detailed) detailed = !project_shaft(face, receiver, to_face, axis, cell, list_base, range);
        vec3 transmitted;
        if (detailed)
            transmitted = sampled_face(receiver, to_face, axis, cell, max(1.0, budget * faces[axis]));
        else
            transmitted = integrated_transmission(face);
        total += faces[axis] * transmitted;
    }
    return total;
}

vec3 apertureLight(vec3 receiver, vec3 to_light, ivec3 cell, uint type, float budget) {
    vec2 shift = aperture_phase(cell);

    vec3 phase = vec3(shift, fract(shift.x + shift.y));
    vec3 sum = vec3(0.0);
    for (int index = 0; index < int(ceil(budget)); index++) {
        vec3 lattice = fract(phase + float(index) * (vec3(3.0, 9.0, 2.0) / float(LAMP_SAMPLES)));
        vec3 offset = emitterRadius(type) * (2.0 * lattice - 1.0);
        float weight = min(1.0, budget - float(index));
        sum += weight * lampSegment(receiver, to_light + offset, cell);
    }
    return sum / budget;
}

struct LampRay {
    ivec3 cell;
    uint kind;
    vec3 to_light;
    vec3 direction;
    float distance_squared;
};

vec3 local_shadow(vec3 receiver_position, vec3 surface_normal, LampRay ray, BeamMasks visibility, uint lamp_bit,
                  int list_base, vec3 unoccluded, float background, float field_radiance) {
    ivec3 receiver = ivec3(floor(receiver_position));
    if (ray.cell == receiver) return vec3(1.0);
    vec3 transmittance = vec3(1.0);
    if ((visibility.clear_path & lamp_bit) == 0u) {
        float budget = float(LAMP_SAMPLES);
        if (temporal_sampling_enabled) {
            // A bright specular lobe can dominate even on a dark conductor.
            float signal = peak(unoccluded * KV_LAMPS);
            float contrast = signal / (signal + background);
            budget = mix(5.0, budget, smoothstep(0.0, 1.0, contrast));

            // The directional field is already part of this pixel. Spend the
            // full aperture budget if this lamp can change it by one sample
            // or more. Keep a visibility ray even for the faintest light.
            float share = signal / max(1e-8, signal + field_radiance);
            budget = mix(1.0, budget, smoothstep(0.0, 1.0, share * budget));
        }
        if (ray.kind == KV_SOLID) {
            ivec2 range = ivec2(0);
            if ((visibility.cubes_only & lamp_bit) != 0u)
                range = obstacle_range(list_base, findLSB(lamp_bit));
            transmittance = box_transmission(receiver_position, ray.to_light, ray.cell, list_base, range, budget);
        } else {
            transmittance = apertureLight(receiver_position, ray.to_light, ray.cell, ray.kind, budget);
        }
    }
    if (ray.distance_squared < 100.0 && peak(transmittance) > 0.01) {
        float emitter_half_extent = ray.kind == KV_SOLID ? 0.5 : max(emitterRadius(ray.kind), 0.2);
        float projected_half_extent =
            emitter_half_extent / max(abs(ray.direction.x), max(abs(ray.direction.y), abs(ray.direction.z)));
        float contact_range = min(sqrt(ray.distance_squared) - projected_half_extent - 0.08, 1.25);
        transmittance *=
            screenContactShadow(receiver_position - eyePoint(), surface_normal, ray.direction, contact_range);
    }
    return transmittance;
}

vec3 localRadiance(vec3 receiver_position, ivec3 owner, vec3 surface_normal, vec3 cached_diffuse,
                   LampFootprint footprint, Highlight specular_lobe, vec3 diffuse, float background,
                   out vec3 specular) {
    specular = vec3(0.0);
    int tile = lightTile(receiver_position);
    int count = int(lights[tile]);
    if (count == 0) return cached_diffuse;
    ivec3 receiver = ivec3(floor(receiver_position));
    bool dense = count > DETAIL_LIMIT;
    // At low density even a distant lamp can cast the only shadow in
    // the room. Fade the whole partition across tile boundaries.
    float isolated = dense ? 0.0 : 1.0 - crowdCoverage(tile, receiver_position, DETAIL_LIMIT);
    vec3 sum = cached_diffuse * (1.0 - isolated);
    float field_radiance = peak(diffuse * sum * KV_LAMPS);
    LampCursor cursor = beginLamps(tile, count);
    BeamMasks visibility = BeamMasks(0u, 0u, 0u);
    ivec3 probe_cell = receiver - gridBase();
    int list_base = 0;
    int cached_count = -1;
    if (inGrid(probe_cell)) {
        int probe_index = gridIndex(probe_cell);
        visibility = read_beam_masks(probe_index, dense);
        list_base = lamp_list_base(probe_index);
        if (dense) {
            cached_count = int(probeData[list_base].x) - 1;
        }
    }
    for (;;) {
        ivec3 cell;
        uint lamp_bit, kind;
        if (cached_count >= 0) {
            if (cursor.index == cached_count) break;
            load_geometry(list_base, cursor.index + 1, cell, kind);
            lamp_bit = beam_bit(cursor.index++);
        } else if (!nextLamp(cursor, tile, count, receiver, cell, lamp_bit)) break;
        if ((visibility.opaque & lamp_bit) != 0u || cell == owner) continue;
        uint emitter = texelFetch(voxelScene, cell, 0).r;
        if (cached_count < 0) kind = kind_at(cell);
        vec3 to_light = lampCenter(cell, kind) - receiver_position;
        float distance_squared = dot(to_light, to_light);
        vec3 light_direction = to_light * inversesqrt(max(0.0001, distance_squared));
        float light_cosine = dot(surface_normal, light_direction);
        if (light_cosine <= 0.001) continue;
        float level = cellGlow(emitter);
        float intensity = lampIntensity(level, distance_squared, kind == KV_SOLID);
        if (intensity <= 0.0) continue;
        vec3 tint = emitter_tint(emitter);
        float projection = 1.0;
        if (isolated < 1.0) {
            DiffuseSupport support = diffuse_support(level, kind, tint);
            projection = mix(receiver_fraction(footprint, cell, support), 1.0, isolated);
        }
        float gloss_weight = mix(nearLampWeight(distance_squared), 1.0, isolated);
        if (projection <= 0.0 && (specular_lobe.alpha2 <= 0.0 || gloss_weight <= 0.0)) continue;
        vec3 source = tint * intensity;
        vec3 highlight = vec3(0.0);
        if (gloss_weight > 0.0 && specular_lobe.alpha2 > 0.0) {
            float emitter_radius = emitterRadius(kind);
            float angular_radius_squared =
                emitter_radius * emitter_radius / (distance_squared + emitter_radius * emitter_radius);
            highlight = max(0.0, dot(specular_lobe.normal, light_direction))
                        * ggx(specular_lobe, light_direction, angular_radius_squared);
        }
        // Sharp highlights retain their own range even when this lamp's
        // diffuse term has been integrated entirely into the field.
        highlight *= gloss_weight;
        if (projection <= 0.0 && peak(highlight) <= 0.0) continue;
        vec3 unoccluded = (light_cosine * projection * diffuse + highlight) * source;
        LampRay ray = LampRay(cell, kind, to_light, light_direction, distance_squared);
        source *= local_shadow(receiver_position, surface_normal, ray, visibility, lamp_bit, list_base, unoccluded,
                               background, field_radiance);
        if (projection > 0.0) sum += source * (light_cosine * projection);
        specular += source * highlight;
    }
    return sum;
}
