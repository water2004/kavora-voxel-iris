#include "/lib/light/emitters.glsl"
#include "/lib/light/projection_grid.glsl"
uniform sampler2D colortex18, colortex21;

// Interpolate the energy and its first moment before recovering the
// direction. Opposing lights broaden the highlight instead of producing
// a sharp specular peak along their bisector.
vec3 projected_irradiance(ivec2 pixel, out vec3 moment) {
    vec4 data = texelFetch(colortex21, pixel, 0);
    if (data.w < 0.0) {
        moment = decode_lamp_moment(data);
        return data.rgb;
    }
    ivec2 first = pixel - projection_offset(pixel);
    vec3 total = vec3(0.0);
    moment = vec3(0.0);
    for (int corner = 0; corner < 4; ++corner) {
        float weight = data[corner];
        if (weight <= 0.0) continue;
        ivec2 offset = ivec2(corner & 1, corner >> 1) * projection_step;
        vec4 anchor = texelFetch(colortex21, first + offset, 0);
        total += weight * anchor.rgb;
        moment += weight * decode_lamp_moment(anchor);
    }
    float scale = 1.0 / max(dot(data, vec4(1.0)), projection_weight_unit);
    moment *= scale;
    return total * scale;
}

// The grid has already applied the geometric cosine. Replace it only
// for the directional part, retaining the plane's energy at grazing angles.
vec3 projected_response(ivec2 pixel, Surface surface, Highlight lobe, vec3 broad, out vec3 specular) {
    vec3 moment;
    vec3 irradiance = projected_irradiance(pixel, moment);
    float magnitude = length(moment);
    float rim_cosine = saturate(2.0 * magnitude / max(1e-12, luminance(irradiance)) - 1.0);
    specular = broad * irradiance;
    if (rim_cosine <= 0.0) return irradiance;
    vec3 direction = moment / magnitude;
    float plane = max(0.0, dot(surface.face_normal, direction));
    float angular_radius_squared = 1.0 - rim_cosine * rim_cosine;
    float diffuse_gain = lamp_diffuse_gain(surface, direction, plane, angular_radius_squared);

    // The highlight still resolves the full relief normal. Limit the
    // division by the angular precision of the stored direction.
    float relief = direct_cosine(surface.face_normal, lobe.normal, direction);
    float specular_gain = 1.0 + rim_cosine * (relief - plane) / max(plane, 1.0 / moment_axis_scale);
    vec3 highlight = ggx(lobe, direction, angular_radius_squared);
    specular = mix(specular, irradiance * specular_gain * highlight, rim_cosine);
    return irradiance * mix(1.0, diffuse_gain, rim_cosine);
}

vec3 held_visibility(vec3 receiver_position, vec3 delta, vec3 light_direction, float radius) {
    vec3 axis = abs(light_direction.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 sample_tangent = normalize(cross(light_direction, axis)) * (0.5 * radius);
    vec3 sample_bitangent = cross(light_direction, sample_tangent);
    vec3 transmittance = vec3(0.0);
    for (int corner_index = 0; corner_index < 4; corner_index++) {
        vec3 sample_offset = delta + ((corner_index & 1) != 0 ? sample_tangent : -sample_tangent)
                           + (corner_index >= 2 ? sample_bitangent : -sample_bitangent);
        transmittance += lamp_segment_transmission(receiver_position, sample_offset, ivec3(-1));
    }
    return transmittance * 0.25;
}

// Static emitters also appear in world reflections. A held light has
// no matching emitter there and must keep its full specular lobe.
void accumulate_held_lights(vec3 receiver, Surface surface, Highlight highlight, inout LocalLighting lighting) {
    vec3 normal = surface.face_normal;
    vec3 held_diffuse = vec3(0.0);
    for (int hand = 0; hand < 2; hand++) {
        HeldLight light;
        if (!held_light_at(hand, receiver, light)) continue;
        float plane_cosine = dot(normal, light.direction);
        if (plane_cosine <= 0.0) continue;
        vec3 visibility = held_visibility(receiver, light.to_light, light.direction, HELD_LIGHT_RADIUS);
        vec3 incoming = light.radiance * visibility;
        float radius_squared = HELD_LIGHT_RADIUS * HELD_LIGHT_RADIUS;
        float angular_radius_squared = radius_squared / (light.distance_squared + radius_squared);
        float gain = lamp_diffuse_gain(surface, light.direction, plane_cosine, angular_radius_squared);
        held_diffuse += incoming * (plane_cosine * gain);
        if (highlight.alpha2 > 0.0) {
            float specular_cosine = direct_cosine(normal, highlight.normal, light.direction);
            lighting.specular += incoming * specular_cosine * ggx(highlight, light.direction, angular_radius_squared);
        }
    }
    lighting.diffuse += held_diffuse;
}

// Only the camera resolves individual emitters and the projected shadow
// buffer. The incident direction is evaluated at the receiving surface.
LocalLighting camera_lamps(ivec2 pixel, Surface surface, LampOwner owner, SurfaceResponse response) {
    ProbeLighting probes = sample_probes(surface, RESIDUAL_LAMP_FIELD);
    vec3 regional = vec3(0.0);
    if (probes.near_weight < 1.0) regional = texelFetch(colortex18, pixel, 0).rgb;
    if (probes.near_weight <= 0.0) return LocalLighting(probes.indirect, regional * KV_LAMPS, vec3(0.0));

    LampReceiver receiver = locate_lamp_receiver(camera_to_grid(surface.position), surface.face_normal, owner);
    Highlight highlight = response.highlight;
    vec3 broad_fraction = 1.0 - min(vec3(1.0), response.mirror / max(response.reflected, vec3(1e-5)));
    Highlight tail = lamp_highlight_tail(highlight, broad_fraction);
    float isolated = isolated_share(receiver.tile, receiver.position);
    vec3 broad = response.reflected * highlight.coherent_area;
    vec3 projected_specular = vec3(0.0);
    vec3 projected = vec3(0.0);
    if (isolated < 1.0 && lamp_tiles[receiver.tile].projected_pages != 0u)
        projected = projected_response(pixel, surface, tail, broad, projected_specular);
    LocalLighting lighting = LocalLighting(probes.indirect, (probes.lamps + projected) * (1.0 - isolated), vec3(0.0));
    accumulate_near_lamps(receiver, surface, probes.footprint, isolated, tail, response.material.albedo, lighting);
    lighting.specular += (probes.lamps * broad + projected_specular) * (1.0 - isolated);
    lighting.specular *= broad_fraction;
    accumulate_held_lights(receiver.position, surface, highlight, lighting);

    lighting.diffuse = mix(regional, lighting.diffuse, probes.near_weight) * KV_LAMPS;
    lighting.specular *= probes.near_weight * KV_LAMPS;
    return lighting;
}
