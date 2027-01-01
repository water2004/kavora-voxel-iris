vec3 scatter_probe_lobes(int probe_index, vec3 ray, float anisotropy) {
    int first_axis = 3 * probe_index;
    vec3 lobe_sum = vec3(0.0), directional_moment = vec3(0.0);
    for (int axis = 0; axis < 3; axis++) {
        uvec2 pair = filtered_lobe_pair(first_axis + axis);
        vec3 positive_lobe = unpack_radiance(pair.x), negative_lobe = unpack_radiance(pair.y);
        lobe_sum += positive_lobe + negative_lobe;
        directional_moment += (positive_lobe - negative_lobe) * ray[axis];
    }
    return max(vec3(0.0), lobe_sum / 6.0 + 0.75 * anisotropy * directional_moment);
}

float henyey_greenstein(float scatter_cosine, float anisotropy) {
    float inverse_phase_root =
        inversesqrt(max(0.001, 1.0 + anisotropy * anisotropy - 2.0 * anisotropy * scatter_cosine));
    // E/pi in the directional beam. Fold pi into the normalized phase.
    return 0.25 * (1.0 - anisotropy * anisotropy) * inverse_phase_root * inverse_phase_root * inverse_phase_root;
}

// Sample incoming light at cell centres. Both the stationary lamp field
// and the fine probes use the same spatial weights through their overlap.
struct MediumLight {
    vec3 indirect;
    vec3 lamps;
    vec3 beam_transmission;
    float probe_coverage;
    float sky_access;
    float medium_fraction;
};

vec3 scatter_lamps(vec3 lamp_energy, vec3 direction_moment, vec3 ray, float anisotropy) {
    float directionality = length(direction_moment);
    float cosine = clamp(dot(direction_moment, ray) / max(0.001, directionality), -1.0, 1.0);
    float width = inversesqrt(1.0 + luminance(lamp_energy));
    return lamp_energy * mix(1.0, 4.0 * henyey_greenstein(cosine, anisotropy * width), min(1.0, directionality));
}

vec3 scatter_lamp_field(uvec2 entry, vec3 ray, float anisotropy) {
    if (!has_incident_light(entry)) return vec3(0.0);
    return scatter_lamps(unpack_radiance(entry.y), light_direction_moment(entry), ray, anisotropy);
}

vec3 medium_skylight(vec3 ray, float anisotropy) {
#ifdef KV_END
    return max(vec3(0.0), diffuse_sky_light() + anisotropy * (end_sky_gradient() * ray));
#else
    return diffuse_sky_light() * 0.63;
#endif
}

MediumLight local_medium_light(vec3 sample_position, vec3 ray, float anisotropy, bool underwater,
                               float distant_sky_access, vec3 sky) {
    MediumLight lighting = MediumLight(vec3(0.0), vec3(0.0), vec3(0.0), 0.0, 0.0, 0.0);
    vec3 grid_position = sample_position - 0.5;
    ivec3 base = ivec3(floor(grid_position));
    vec3 cell_fraction = fract(grid_position);
    float local_coverage = voxel_window_weight(sample_position);
    float sky_weight = 0.0;
    // Missing cells have ambient sky, never a stale wrapped light sample.
    // Mask the other medium before normalization. Its share of the path
    // contributes no extinction to this slice.
    uint reachable = 0u;
    for (int steps = 0; steps < 8; steps++) {
        if (!connected_probe_corner(steps, reachable)) continue;
        int corner = nearest_probe_corner(cell_fraction) ^ steps;
        ivec3 offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
        ivec3 cell = base + offset;
        uvec2 voxel = load_voxel(cell);
        uint type = voxel_kind(voxel);
        if (type == KV_SOLID || (!underwater && type == KV_WATER)) continue;
        reachable |= 1u << steps;
        vec3 axis_weights = mix(1.0 - cell_fraction, cell_fraction, vec3(offset));
        float corner_weight = axis_weights.x * axis_weights.y * axis_weights.z;
        float voxel_coverage = type == KV_UNKNOWN ? 0.0 : local_coverage;
        float sky_access =
            mix(distant_sky_access, type == KV_AIR ? distant_sky_access : voxel_sky_access(voxel), voxel_coverage);
        lighting.medium_fraction += corner_weight;
        lighting.sky_access += corner_weight * sky_access;
        uvec2 stationary = stationary_lamp_field(cell);
        lighting.lamps += corner_weight * unpack_radiance(stationary.x);
        ivec3 probe_cell = cell - probe_grid_origin();
        float probe_coverage = in_probe_grid(probe_cell) ? probe_grid_weight(probe_cell) : 0.0;
        if (probe_coverage > 0.0) {
            int probe_index = probe_grid_index(probe_cell);
            uvec2 direct = direct_probe(probe_index);
            float weight = corner_weight * probe_coverage;
            lighting.probe_coverage += weight;
            lighting.beam_transmission += weight * unpackUnorm4x8(direct.x).rgb;
            lighting.lamps += weight * scatter_lamp_field(direct, ray, anisotropy);
            lighting.indirect += weight * scatter_probe_lobes(probe_index, ray, anisotropy);
        }
        if (probe_coverage < 1.0) {
            // Integrate the incoming field with the phase function, not the surface cosine.
            float outer_weight = corner_weight * (1.0 - probe_coverage);
            lighting.indirect += outer_weight * KV_LAMPS * outer_bounce_irradiance(cell, 3.0 * anisotropy * ray);
            lighting.lamps += outer_weight * scatter_lamp_field(stationary, ray, anisotropy);
            sky_weight += outer_weight * (is_end ? 1.0 : sky_access);
        }
    }
    float inverse_fill = 1.0 / max(1e-5, lighting.medium_fraction);
    lighting.indirect = (lighting.indirect + sky_weight * sky) * inverse_fill;
    lighting.lamps *= inverse_fill;
    lighting.beam_transmission /= max(1e-5, lighting.probe_coverage);
    lighting.probe_coverage *= inverse_fill;
    lighting.sky_access *= inverse_fill;
    return lighting;
}

#include "/lib/volume/regional.glsl"

// Weight light by the fraction of the slice occupied by the medium.
// The overlap follows the eye continuously across grid recentres.
MediumLight medium_incident_light(vec3 sample_position, vec3 ray, float anisotropy, bool underwater, float width) {
    vec3 eye_offset = sample_position - eye_in_grid();
    float local_weight = voxel_support(eye_offset, NEAR_LAMP_RADIUS);
    float sky_access = is_nether ? 0.0 : (is_end ? 1.0 : eye_sky_access());
    vec3 sky = medium_skylight(ray, anisotropy);
    MediumLight light = MediumLight(sky * sky_access, vec3(0.0), vec3(0.0), 0.0, sky_access, 1.0);
    if (local_weight > 0.0) {
        light = local_medium_light(sample_position, ray, anisotropy, underwater, sky_access, sky);
        if (local_weight >= 1.0) return light;
    }
    vec3 lamps = vec3(0.0);
    if (underwater || KV_FOG_LAMPS > 0.0) lamps = regional_scattering(eye_offset, ray, width, anisotropy);
    float distant_fill = 1.0 - local_weight;
    light.medium_fraction = local_weight * light.medium_fraction + distant_fill;
    float distant_share = distant_fill / light.medium_fraction;
    light.indirect = mix(light.indirect, sky * sky_access, distant_share);
    light.lamps = mix(light.lamps, lamps, distant_share);
    light.sky_access = mix(light.sky_access, sky_access, distant_share);
    light.probe_coverage *= 1.0 - distant_share;
    return light;
}
