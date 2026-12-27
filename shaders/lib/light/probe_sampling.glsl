#include "/lib/light/lamp_footprint.glsl"

// Both caches store the same six cosine integrals. Read the residual
// direct light and indirect light together with one set of normal weights.
vec3 probe_irradiance(ivec3 cell, vec3 normal, float sky_access, bool use_full_lamp_field, out vec3 direct) {
    ivec3 probe = cell - probe_grid_origin();
    float coverage = in_probe_grid(probe) ? probe_grid_weight(probe) : 0.0;
    vec3 outer = vec3(0.0);
    if (coverage < 1.0)
        outer = ambientSky(normal, sky_access) + KV_LAMPS * outer_bounce_irradiance(cell, 2.0 * normal);

    int surface_base_index = surface_lamp_index(world_slot_index(cell));
    vec3 indirect = vec3(0.0);
    direct = use_full_lamp_field ? full_lamp_irradiance(cell, normal) : vec3(0.0);
    for (int axis = 0; axis < 3; ++axis) {
        if (abs(normal[axis]) < 0.001) continue;
        int side = int(normal[axis] < 0.0);
        float weight = normal[axis] * normal[axis];
        if (!use_full_lamp_field) direct += weight * lamp_lobe(lamp_data[surface_base_index + axis][side]);
        if (coverage > 0.0) {
            uvec2 pair = filtered_lobe_pair(3 * probe_grid_index(probe) + axis);
            indirect += weight * unpack_radiance(pair[side]);
        }
    }
    return mix(outer, indirect, coverage);
}

vec3 interpolated_lamp_flux(vec3 camera_relative_position) {
    vec3 grid_position = camera_to_grid(camera_relative_position) - 0.5;
    ivec3 base_cell = ivec3(floor(grid_position));
    vec3 fraction = fract(grid_position);
    vec3 interpolated_light = vec3(0.0);
    for (int corner = 0; corner < 8; corner++) {
        ivec3 cell_offset = ivec3(corner & 1, (corner >> 1) & 1, corner >> 2);
        vec3 axis_weight = mix(1.0 - fraction, fraction, vec3(cell_offset));
        float corner_weight = axis_weight.x * axis_weight.y * axis_weight.z;
        interpolated_light += corner_weight * mean_lamp_radiance(base_cell + cell_offset);
    }
    vec3 border = min(grid_position, vec3(voxel_extent) - grid_position);
    float grid_weight = smoothstep(0.0, 8.0, min(border.x, min(border.y, border.z)));
    return interpolated_light * grid_weight;
}

struct ProbeLighting {
    float near_weight;
    vec3 lamps;
    vec3 indirect;
    LampFootprint footprint;
};

// Camera shading adds detailed lamps separately. Other rays need the
// complete lamp field, including energy reserved for those detailed lights.
const bool RESIDUAL_LAMP_FIELD = false;
const bool FULL_LAMP_FIELD = true;

ProbeLighting sample_probes(Surface surface, bool use_full_lamp_field) {
    float near_weight = voxel_support(surface.position, NEAR_LAMP_RADIUS);
    float sky_access = is_overworld ? surface.sky_access : 1.0;
    vec3 ambient = ambientSky(surface.face_normal, sky_access);
    if (near_weight <= 0.0) {
        LampFootprint empty = LampFootprint(ivec3(0), vec4(0.0), vec4(0.0));
        return ProbeLighting(0.0, vec3(0.0), ambient, empty);
    }
    vec3 grid = surface_probe_grid(camera_to_grid(surface.position), surface.face_normal);
    LampFootprint footprint = LampFootprint(ivec3(floor(grid)), vec4(0.0), vec4(0.0));
    vec3 indirect = vec3(0.0), lamps = vec3(0.0);
    float valid_weight = 0.0;
    for (int corner = 0; corner < 8; ++corner) {
        ivec3 cell;
        float weight = add_probe_corner(footprint, fract(grid), corner, cell);
        if (weight <= 0.0) continue;
        vec3 direct;
        indirect += weight * probe_irradiance(cell, surface.face_normal, sky_access, use_full_lamp_field, direct);
        lamps += direct * weight;
        valid_weight += weight;
    }
    // Only open probes participate. Missing weight denotes missing support, not absorption.
    float scale = normalize_footprint(footprint, valid_weight);
    ambient = mix(ambient, indirect * scale, near_weight);
    return ProbeLighting(near_weight, lamps * scale, ambient, footprint);
}
