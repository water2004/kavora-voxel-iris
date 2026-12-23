float volume_coverage(vec3 sample_position) {
    vec3 eye_offset = sample_position - eyePoint();
    return (1.0 - smoothstep(37.0, 53.0, length(eye_offset.xz)))
           * (1.0 - smoothstep(12.0, 21.0, abs(eye_offset.y)));
}

vec3 probeScatter(int probe_index, vec3 ray, float anisotropy) {
    int first_axis = 3 * probe_index;
    vec3 lobe_sum = vec3(0.0), directional_moment = vec3(0.0);
    for (int axis = 0; axis < 3; axis++) {
        uvec2 pair = filteredLobe(first_axis + axis);
        vec3 positive_lobe = energy(pair.x), negative_lobe = energy(pair.y);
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
    float voxel_coverage;
    float medium_fraction;
};

vec3 probeLamp(uvec2 entry, vec3 ray, float anisotropy) {
    if ((entry.y & 0xffffffu) == 0u) return vec3(0.0);
    vec3 lamp_energy = energy(entry.y);
    vec3 direction_moment = lampMoment(entry);
    float directionality = length(direction_moment);
    float cosine = clamp(dot(direction_moment, ray) / max(0.001, directionality), -1.0, 1.0);
    float width = inversesqrt(1.0 + luminance(lamp_energy));
    return lamp_energy * mix(1.0, 4.0 * henyey_greenstein(cosine, anisotropy * width), min(1.0, directionality));
}

MediumLight mediumLight(vec3 sample_position, vec3 ray, float anisotropy, bool underwater) {
    MediumLight lighting = MediumLight(vec3(0.0), vec3(0.0), vec3(0.0), 0.0, 0.0, 0.0, 0.0);
    vec3 grid_position = sample_position - 0.5;
    ivec3 base = ivec3(floor(grid_position));
    vec3 cell_fraction = fract(grid_position);
    float local_coverage = volume_coverage(sample_position);
    float distant_sky_access = is_nether ? 0.0 : (is_end ? 1.0 : float(eyeBrightnessSmooth.y) / 240.0);
    float sky_weight = 0.0;
    // Missing cells have ambient sky, never a stale wrapped light sample.
    // Mask the other medium before normalization. Its share of the path
    // contributes no extinction to this slice.
    for (int corner = 0; corner < 8; corner++) {
        ivec3 offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
        ivec3 cell = base + offset;
        uvec2 voxel = worldLoad(cell);
        uint type = worldKind(voxel);
        if (type == KV_SOLID || (!underwater && type == KV_WATER)) continue;
        vec3 axis_weights = mix(1.0 - cell_fraction, cell_fraction, vec3(offset));
        float corner_weight = axis_weights.x * axis_weights.y * axis_weights.z;
        float voxel_coverage = type == KV_UNKNOWN ? 0.0 : local_coverage;
        float sky_access =
            mix(distant_sky_access, type == KV_AIR ? distant_sky_access : skyAccess(voxel), voxel_coverage);
        lighting.medium_fraction += corner_weight;
        lighting.voxel_coverage += corner_weight * voxel_coverage;
        lighting.sky_access += corner_weight * sky_access;
        ivec3 probe_cell = cell - gridBase();
        float probe_coverage = inGrid(probe_cell) ? gridCoverage(probe_cell) : 0.0;
        if (probe_coverage > 0.0) {
            int probe_index = gridIndex(probe_cell);
            uvec2 direct = directProbe(probe_index);
            float weight = corner_weight * probe_coverage;
            lighting.probe_coverage += weight;
            lighting.beam_transmission += weight * unpackUnorm4x8(direct.x).rgb;
            lighting.lamps += weight * probeLamp(direct, ray, anisotropy);
            lighting.indirect += weight * probeScatter(probe_index, ray, anisotropy);
        }
        if (probe_coverage < 1.0) {
            // Integrate the incoming field with the phase function, not the surface cosine.
            lighting.indirect +=
                corner_weight * (1.0 - probe_coverage) * KV_LAMPS * outerIrradiance(cell, 3.0 * anisotropy * ray);
            lighting.lamps += (corner_weight * (1.0 - probe_coverage)) * probeLamp(lampAt(cell), ray, anisotropy);
            sky_weight += corner_weight * (1.0 - probe_coverage) * (is_end ? 1.0 : sky_access);
        }
    }
#ifdef KV_END
    vec3 sky = max(vec3(0.0), skyIrradiance() + anisotropy * (endGradient() * ray));
#else
    vec3 sky = skyIrradiance() * 0.63;
#endif
    float inverse_fill = 1.0 / max(1e-5, lighting.medium_fraction);
    lighting.indirect = (lighting.indirect + sky_weight * sky) * inverse_fill;
    lighting.lamps *= inverse_fill;
    lighting.beam_transmission /= max(1e-5, lighting.probe_coverage);
    lighting.probe_coverage *= inverse_fill;
    lighting.sky_access *= inverse_fill;
    lighting.voxel_coverage *= inverse_fill;
    return lighting;
}
