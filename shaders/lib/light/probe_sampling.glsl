// Both caches store the same six cosine integrals. Read the residual
// direct light and indirect light together with one set of normal weights.
vec3 probe_irradiance(ivec3 cell, vec3 normal, float sky_access, bool secondary, out vec3 direct) {
    ivec3 probe = cell - gridBase();
    float coverage = inGrid(probe) ? gridCoverage(probe) : 0.0;
    vec3 outer = vec3(0.0);
    if (coverage < 1.0)
        outer = ambientSky(normal, sky_access) + KV_LAMPS * outerIrradiance(cell, 2.0 * normal);

    int surface_base_index = surface_lamp_index(world_slot_index(cell));
    vec3 indirect = vec3(0.0);
    direct = secondary ? lampIrradiance(cell, normal) : vec3(0.0);
    for (int axis = 0; axis < 3; ++axis) {
        if (abs(normal[axis]) < 0.001) continue;
        int side = int(normal[axis] < 0.0);
        float weight = normal[axis] * normal[axis];
        if (!secondary) direct += weight * lamp_lobe(lampData[surface_base_index + axis][side]);
        if (coverage > 0.0) indirect += weight * energy(filteredLobe(3 * gridIndex(probe) + axis)[side]);
    }
    return mix(outer, indirect, coverage);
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
    LampFootprint footprint;
};

ProbeLighting sample_probes(vec3 grid_position, vec3 surface_normal, float sky_access, bool secondary) {
    vec3 bounce = vec3(0.0);
    vec3 fraction = fract(grid_position - 0.5);
    ivec3 base_cell = ivec3(floor(grid_position - 0.5));
    LampFootprint footprint = LampFootprint(base_cell, vec4(0.0), vec4(0.0));
    vec3 lamps = vec3(0.0);
    float valid_weight = 0.0;
    for (int corner = 0; corner < 8; corner++) {
        ivec3 cell_offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
        vec3 axis_weight = mix(1.0 - fraction, fraction, vec3(cell_offset));
        float weight = axis_weight.x * axis_weight.y * axis_weight.z;
        if (weight <= 0.0) continue;
        ivec3 cell = base_cell + cell_offset;
        uint kind = kind_at(cell);
        if (kind == KV_SOLID || kind == KV_UNKNOWN) continue;
        vec3 direct;
        bounce += weight * probe_irradiance(cell, surface_normal, sky_access, secondary, direct);
        if (corner < 4)
            footprint.lower[corner] = weight;
        else
            footprint.upper[corner - 4] = weight;
        lamps += direct * weight;
        valid_weight += weight;
    }
    float ambient_occlusion = mix(1.0, 0.60 + 0.40 * sqrt(min(1.0, valid_weight)), KV_AO_STRENGTH);
    float normalization = valid_weight > 0.0 ? 1.0 / valid_weight : 0.0;
    footprint.lower *= normalization;
    footprint.upper *= normalization;
    return ProbeLighting(lamps * normalization, bounce * (normalization * ambient_occlusion), footprint);
}
