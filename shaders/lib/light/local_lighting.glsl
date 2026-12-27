struct LocalLighting {
    vec3 ambient;
    vec3 diffuse;
    vec3 specular;
};

// Only the camera pass owns the projection buffer and traces individual
// lamp silhouettes. Ray hits read the full directional field instead.
#ifdef KV_PRIMARY_LIGHTING
const bool secondary_hit = false;
#include "/lib/light/emitters.glsl"
#include "/lib/light/projection_grid.glsl"
uniform sampler2D colortex18, colortex21;

// Grid points and uncovered edges store irradiance directly. A receiver
// with support on the same plane instead stores four interpolation weights.
vec3 projected_irradiance(ivec2 pixel) {
    vec4 sample_or_weights = texelFetch(colortex18, pixel, 0);
    if (sample_or_weights.w < 0.0) return sample_or_weights.rgb;
    ivec2 first = pixel - ((pixel - sample_step / 2) & (sample_step - 1));
    vec3 total = vec3(0.0);
    for (int corner = 0; corner < 4; ++corner) {
        float weight = sample_or_weights[corner];
        if (weight <= 0.0) continue;
        ivec2 offset = ivec2(corner & 1, corner >> 1) * sample_step;
        total += weight * texelFetch(colortex18, first + offset, 0).rgb;
    }
    return total / dot(sample_or_weights, vec4(1.0));
}

vec3 held_visibility(vec3 receiver_position, vec3 delta, vec3 light_direction, float radius) {
    vec3 axis = abs(light_direction.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 sample_tangent = normalize(cross(light_direction, axis)) * (0.5 * radius);
    vec3 sample_bitangent = cross(light_direction, sample_tangent);
    vec3 transmittance = vec3(0.0);
    for (int corner_index = 0; corner_index < 4; corner_index++) {
        vec3 sampleDelta = delta + ((corner_index & 1) != 0 ? sample_tangent : -sample_tangent)
                           + (corner_index >= 2 ? sample_bitangent : -sample_bitangent);
        transmittance += lampSegment(receiver_position, sampleDelta, ivec3(-1));
    }
    return transmittance * 0.25;
}
#else
const bool secondary_hit = true;
#endif

LocalLighting local_lighting(Surface surface, ivec3 emitter_cell, Highlight highlight, vec3 albedo,
                             vec3 broad_fraction) {
    vec3 normal = surface.face_normal;
    float grid_weight = voxel_support(surface.position, NEAR_LAMP_RADIUS);
    float sky_access = is_overworld ? surface.sky_access : 1.0;
    vec3 ambient = ambientSky(normal, sky_access);
    vec3 regional = vec3(0.0);
    if (grid_weight < 1.0) {
#ifdef KV_PRIMARY_LIGHTING
        regional = texelFetch(colortex21, ivec2(gl_FragCoord.xy), 0).rgb;
#else
        // A secondary receiver usually has no corresponding screen pixel.
        regional = regional_lighting(surface.position + normal * lamp_receiver_bias, emitter_cell, normal, surface.block_light);
#endif
    }
    if (grid_weight <= 0.0) return LocalLighting(ambient, regional * KV_LAMPS, vec3(0.0));

    vec3 voxel_position = cellSpace(surface.position);
    ProbeLighting probes = sample_probes(voxel_position, normal, sky_access, secondary_hit);
    ambient = mix(ambient, probes.indirect, grid_weight);

#ifdef KV_PRIMARY_LIGHTING
    vec3 receiver = voxel_position + normal * lamp_receiver_bias;
    vec3 specular;
    probes.lamps += projected_irradiance(ivec2(gl_FragCoord.xy));
    vec3 direct = localRadiance(receiver, emitter_cell, normal, probes.lamps, probes.footprint,
                                lampTail(highlight, broad_fraction), albedo, 0.01 + peak(ambient * albedo), specular);
    // Static lamps also appear in traced reflections. Held lights have no
    // matching world geometry, so retain their entire highlight.
    specular *= broad_fraction;
    vec3 held_diffuse = vec3(0.0);
    for (int hand = 0; hand < 2; hand++) {
        HeldLight light;
        if (!held_light_at(hand, receiver, light)) continue;
        float cosine = dot(normal, light.direction);
        if (cosine <= 0.0) continue;
        vec3 visibility = held_visibility(receiver, light.to_light, light.direction, HELD_LIGHT_RADIUS);
        vec3 incoming = light.radiance * visibility;
        held_diffuse += incoming * cosine;
        if (highlight.alpha2 > 0.0) {
            float radius_squared = HELD_LIGHT_RADIUS * HELD_LIGHT_RADIUS;
            float angular_radius_squared = radius_squared / (light.distance_squared + radius_squared);
            specular += incoming * max(0.0, dot(highlight.normal, light.direction))
                        * ggx(highlight, light.direction, angular_radius_squared);
        }
    }
    direct += held_diffuse;
    return LocalLighting(ambient, mix(regional, direct, grid_weight) * KV_LAMPS,
                         specular * (grid_weight * KV_LAMPS));
#else
    vec3 total = mix(regional, probes.lamps, grid_weight);
    return LocalLighting(ambient, total * KV_LAMPS, vec3(0.0));
#endif
}
