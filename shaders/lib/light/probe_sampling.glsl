#include "/lib/light/lamp_footprint.glsl"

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
        if (!secondary) direct += weight * lamp_lobe(lamp_data[surface_base_index + axis][side]);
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

// Only open probes participate. Missing interpolation weight is
// geometric support, not a measurement of absorbed light.
struct ProbeLighting {
    vec3 lamps;
    vec3 indirect;
    LampFootprint footprint;
};

ProbeLighting sample_probes(vec3 position, vec3 face_normal, float sky_access, bool secondary) {
    vec3 grid = surface_probe_grid(position, face_normal);
    LampFootprint footprint = LampFootprint(ivec3(floor(grid)), vec4(0.0), vec4(0.0));
    vec3 indirect = vec3(0.0), lamps = vec3(0.0);
    float valid_weight = 0.0;
    for (int corner = 0; corner < 8; ++corner) {
        ivec3 cell;
        float weight = add_probe_corner(footprint, fract(grid), corner, cell);
        if (weight <= 0.0) continue;
        vec3 direct;
        indirect += weight * probe_irradiance(cell, face_normal, sky_access, secondary, direct);
        lamps += direct * weight;
        valid_weight += weight;
    }
    float scale = normalize_footprint(footprint, valid_weight);
    return ProbeLighting(lamps * scale, indirect * scale, footprint);
}
