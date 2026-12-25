vec3 irradianceAt(ivec3 world_cell, vec3 surface_normal, float sky_access) {
    vec3 distant_irradiance = ambientSky(surface_normal, sky_access);
    ivec3 grid_cell = world_cell - gridBase();
    float grid_weight = inGrid(grid_cell) ? gridCoverage(grid_cell) : 0.0;
    if (grid_weight < 1.0) distant_irradiance += KV_LAMPS * outerIrradiance(world_cell, 2.0 * surface_normal);
    if (grid_weight <= 0.0) return distant_irradiance;
    int first_axis = 3 * gridIndex(grid_cell);
    vec3 irradiance = vec3(0.0);
    for (int axis = 0; axis < 3; axis++) {
        if (abs(surface_normal[axis]) < 0.001) continue;
        uvec2 axis_samples = filteredLobe(first_axis + axis);
        irradiance += surface_normal[axis] * surface_normal[axis]
                      * energy(surface_normal[axis] > 0.0 ? axis_samples.x : axis_samples.y);
    }
    return mix(distant_irradiance, irradiance, grid_weight);
}

vec3 cellFlux(vec3 camera_relative_position) {
    vec3 grid_position = cellSpace(camera_relative_position) - 0.5;
    ivec3 base_cell = ivec3(floor(grid_position));
    vec3 fraction = fract(grid_position);
    vec3 interpolated_light = vec3(0.0);
    for (int corner = 0; corner < 8; corner++) {
        ivec3 cell_offset = ivec3(corner & 1, (corner >> 1) & 1, corner >> 2);
        vec3 axis_weight = mix(1.0 - fraction, fraction, vec3(cell_offset));
        interpolated_light += axis_weight.x * axis_weight.y * axis_weight.z * lampEstimate(base_cell + cell_offset);
    }
    vec3 border = min(grid_position, vec3(extent) - grid_position);
    float grid_weight = smoothstep(0.0, 8.0, min(border.x, min(border.y, border.z)));
    return interpolated_light * grid_weight;
}

// Resolve irradiance on the receiving side of the surface. Cells touching
// the receiver have a finite footprint. Missing solid-angle support at a
// corner contributes local occlusion independently of the normalized light.
struct ProbeLighting {
    vec3 lamps;
    vec3 indirect;
};

ProbeLighting sample_probes(vec3 grid_position, vec3 surface_normal, float sky_access, bool all_lamps) {
    vec3 bounce = vec3(0.0);
    vec3 fraction = fract(grid_position - 0.5);
    ivec3 base_cell = ivec3(floor(grid_position - 0.5));
    vec3 lamps = vec3(0.0);
    float valid_weight = 0.0;
    for (int corner = 0; corner < 8; corner++) {
        ivec3 cell_offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
        vec3 axis_weight = mix(1.0 - fraction, fraction, vec3(cell_offset));
        float weight = axis_weight.x * axis_weight.y * axis_weight.z;
        if (weight < 0.0005) continue;
        ivec3 cell = base_cell + cell_offset;
        uint kind = kind_at(cell);
        if (kind == KV_SOLID || kind == KV_UNKNOWN) continue;
        // Primary receivers resolve nearby lamps separately. Secondary
        // hits need the full field, including the player's moving lights.
        vec3 direct = all_lamps ? lampIrradiance(cell, surface_normal)
                                : cosineResponse(distantLight(world_slot_index(cell)), surface_normal);
        lamps += direct * weight;
        valid_weight += weight;
        bounce += irradianceAt(cell, surface_normal, sky_access) * weight;
    }
    float ambient_occlusion = mix(1.0, 0.60 + 0.40 * sqrt(min(1.0, valid_weight)), KV_AO_STRENGTH);
    float normalization = max(0.001, valid_weight);
    return ProbeLighting(lamps / normalization, (bounce / normalization) * ambient_occlusion);
}
