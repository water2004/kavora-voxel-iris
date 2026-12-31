#include "/lib/light/lamp_visibility.glsl"
#include "/lib/light/lamp_cluster.glsl"
#include "/lib/light/crowding.glsl"

// A lamp skimming a face can alternate between zero and twice the plane
// irradiance on adjacent relief texels. Fade only that relative contrast
// when the incidence is smaller than the projected normal tilt or lamp cone.
// Return a gain so the projection grid never has to undo its geometric cosine.
float lamp_diffuse_gain(Surface surface, vec3 direction, float plane_cosine, float angular_radius_squared) {
    vec3 tilt = surface.shading_normal - surface.face_normal;
    float cosine_squared = plane_cosine * plane_cosine;
    float tilt_squared = dot(tilt, tilt) * (1.0 - cosine_squared);
    float relief_delta = clamp(dot(tilt, direction), -plane_cosine, plane_cosine);
    return 1.0 + relief_delta * plane_cosine / max(1e-12, cosine_squared + tilt_squared + angular_radius_squared);
}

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

void shade_near_lamps(vec3 receiver_position, LampOwner owner, Surface surface, inout vec3 diffuse_light,
                      float isolated, LampFootprint footprint, Highlight specular_lobe, vec3 albedo, float background,
                      out vec3 specular) {
    specular = vec3(0.0);
    int tile = receiver_tile_index(receiver_position);
    ivec3 receiver = ivec3(floor(receiver_position));
    int source_count = int(lamp_tiles[tile].source_count);
    if (source_count == 0) return;
    LampCursor cursor = begin_lamps(receiver, tile, source_count);
    LampCandidates candidates = select_lamps(cursor, surface.face_normal, footprint.base);
    // With no per-cell beam ordinals to preserve, the brick walk can
    // restrict its search to the eight probes of this pixel.
    if ((candidates.visibility.clear_path | candidates.visibility.opaque) == 0u) {
        cursor.probe_center = vec3(footprint.base) + 0.5;
        cursor.probe_half_span = 0.5;
    }

    float field_radiance = peak(albedo * diffuse_light * KV_LAMPS);
    ivec3 cell;
    bool clear_path;
    BlockLamp lamp;
    float detail_share = 1.0;
    lamp.parts = 0u;
    // Drain each source before advancing the cell cursor. Visibility bits
    // index blocks, so additional faces never shift the next lamp's bit.
    for (;;) {
        if (lamp.parts == 0u) {
            if (!next_candidate(candidates, cursor, cell, clear_path)) break;
            if (owner.present && cell == owner.cell) continue;
            PreparedLamp record = prepared_lamp(cell);
            // Every part of an emitter has the same probe footprint.
            // Reject the whole source before decoding any of its faces.
            if (isolated < 1.0) {
                detail_share = mix(near_diffuse_share(footprint, cell, record.support), 1.0, isolated);
                if (detail_share <= 0.0) continue;
            }
            lamp = record.source;
        }
        LampGeometry shape = take_lamp_part(lamp);
        vec3 to_light = vec3(cell) + shape.center - receiver_position;
        float distance_squared = dot(to_light, to_light);
        vec3 light_direction = to_light * inversesqrt(max(0.0001, distance_squared));
        float plane_cosine = dot(surface.face_normal, light_direction);
        if (plane_cosine <= minimum_lamp_cosine) continue;
        float intensity = lamp_intensity(lamp.normalized_level, distance_squared, shape.radius);
        if (intensity <= 0.0) continue;
        vec3 incoming = lamp.tint * intensity;
        float radius_squared = shape.radius * shape.radius;
        float angular_radius_squared = radius_squared / (distance_squared + radius_squared);
        float diffuse_cosine = plane_cosine * lamp_diffuse_gain(surface, light_direction, plane_cosine, angular_radius_squared);
        vec3 highlight = vec3(0.0);
        if (specular_lobe.alpha2 > 0.0) {
            float specular_cosine = direct_cosine(surface.face_normal, specular_lobe.normal, light_direction);
            highlight = specular_cosine * ggx(specular_lobe, light_direction, angular_radius_squared);
        }
        incoming *= detail_share;
        if (cell != receiver && !clear_path) {
            vec3 unoccluded = (diffuse_cosine * albedo + highlight) * incoming;
            float samples = aperture_budget(unoccluded, background, field_radiance);
            incoming *= lamp_visibility(receiver_position, to_light, cell, shape, samples);
        }
        diffuse_light += incoming * diffuse_cosine;
        specular += incoming * highlight;
    }
}
