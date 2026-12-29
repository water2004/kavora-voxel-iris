#ifndef KV_FIELD
#define KV_FIELD
#include "/lib/light/lamp_cache.glsl"
#include "/lib/light/probe_grid.glsl"
#include "/lib/light/held_lights.glsl"

// A cosine integral for each side of the three axes. Opposite colours
// never share a direction. Axis-aligned faces read just their own lobe.
struct IrradianceCube {
    mat3 positive;
    mat3 negative;
};

void add_direction(inout IrradianceCube cube, vec3 irradiance, vec3 direction) {
    cube.positive += outerProduct(irradiance, max(direction, vec3(0.0)));
    cube.negative += outerProduct(irradiance, max(-direction, vec3(0.0)));
}

// Low 24 bits hold square-root RGB in [0, 4]. Filtered GI lobes use the
// spare high byte for visibility, incident-light records for direction.
const uint radiance_mask = 0x00ffffffu;

uint pack_radiance(vec3 radiance) {
    return packUnorm4x8(vec4(sqrt(max(vec3(0.0), radiance)) * 0.5, 0.0));
}

vec3 unpack_radiance(uint word) {
    vec3 encoded_energy = unpackUnorm4x8(word).rgb;
    return encoded_energy * encoded_energy * 4.0;
}

// The direct lobes have a full word each. A shared exponent keeps
// bright groups of lamps from saturating the unit-scale GI encoding.
// The significands occupy the low three bytes, the exponent the high byte.
uint pack_lamp_lobe(vec3 irradiance) {
    float maximum = peak(irradiance);
    if (maximum <= 0.0) return 0u;
    int exponent;
    frexp(maximum, exponent);
    vec3 scaled = irradiance * exp2(-float(exponent));
    return packUnorm4x8(vec4(scaled, 0.0)) | (uint(exponent + 127) << 24u);
}

vec3 lamp_lobe(uint word) {
    float scale = exp2(float(word >> 24u) - 127.0);
    return unpackUnorm4x8(word).rgb * scale;
}

// Both high bytes carry one direction (three signed 5-bit components).
// The low RGB of y always holds mean incident radiance. The low 24 bits
// of x belong to the producer: sun transmission, cell emission, or an
// open-corner mask. Replacing that payload must preserve the direction.
uvec2 pack_incident_light(uint payload, vec3 mean_radiance, vec3 first_moment) {
    float mean_luminance = max(1e-6, luminance(mean_radiance));
    vec3 normalized_moment = clamp(first_moment / mean_luminance, vec3(-1.0), vec3(1.0));
    uvec3 signed_components = uvec3(ivec3(round(normalized_moment * 15.0))) & 31u;
    uint code = signed_components.x | (signed_components.y << 5u) | (signed_components.z << 10u);
    return uvec2(payload | (code << 24u), pack_radiance(mean_radiance) | ((code >> 8u) << 24u));
}

vec3 sun_transmission_at(int index) {
    return unpackUnorm4x8(direct_probe(index).x).rgb;
}

bool has_incident_light(uvec2 entry) {
    return (entry.y & radiance_mask) != 0u;
}

vec3 light_direction_moment(uvec2 probe) {
    int code = int((probe.x >> 24u) | ((probe.y >> 24u) << 8u));
    return vec3(bitfieldExtract(code, 0, 5), bitfieldExtract(code, 5, 5), bitfieldExtract(code, 10, 5)) / 15.0;
}

// The grid stores the mean over 4 pi. Reconstruct the cosine response
// as a blend between isotropic illumination and one dominant direction.
// This preserves unit mean over all normals, including opposed emitters.
vec3 lamp_cosine_response(uvec2 entry, vec3 surface_normal) {
    if (!has_incident_light(entry)) return vec3(0.0);
    vec3 moment = light_direction_moment(entry);
    float directionality = length(moment);
    float gain = 1.0 - min(directionality, 1.0)
                 + 4.0 * max(0.0, dot(moment, surface_normal)) / max(1.0, directionality);
    return unpack_radiance(entry.y) * gain;
}

vec3 full_lamp_irradiance(ivec3 cell, vec3 surface_normal) {
    vec3 stationary = lamp_cosine_response(stationary_lamp_field(cell), surface_normal);
    ivec3 probe_cell = cell - probe_grid_origin();
    if (!has_moving_lights() || !in_probe_grid(probe_cell)) return stationary;
    vec3 combined = lamp_cosine_response(direct_probe(probe_grid_index(probe_cell)), surface_normal);
    return mix(stationary, combined, probe_grid_weight(probe_cell));
}

// Only participating media see the isotropic energy inside an emitter.
// Incoming surface irradiance excludes it, including in secondary hits.
vec3 mean_lamp_radiance(ivec3 cell) {
    uvec2 entry = stationary_lamp_field(cell);
    ivec3 probe_cell = cell - probe_grid_origin();
    vec3 incident = unpack_radiance(entry.y);
    if (has_moving_lights() && in_probe_grid(probe_cell)) {
        vec3 combined = unpack_radiance(direct_probe(probe_grid_index(probe_cell)).y);
        incident = mix(incident, combined, probe_grid_weight(probe_cell));
    }
    return incident + unpack_radiance(entry.x);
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

vec3 bounce_response(uvec2 entry, vec3 kernel) {
    return unpack_radiance(entry.y) * max(0.0, 1.0 + dot(light_direction_moment(entry), kernel));
}

// Face stencil rather than diagonal taps through corners. Each adjacent
// octant must also be open at the exact position where the stencil crosses.
vec3 outer_bounce_irradiance(ivec3 cell, vec3 kernel) {
    if (!in_voxel_window(cell)) return vec3(0.0);
    ivec3 octant = cell & 1;
    uvec2 center = lamp_data[bounce_index(cell)];
    if (!corner_is_open(center.x, octant)) return vec3(0.0);
    float weight = 3.0;
    vec3 sum = weight * bounce_response(center, kernel);
    for (int axis = 0; axis < 3; axis++) {
        ivec3 other = cell;
        other[axis] += 2 * octant[axis] - 1;
        if (!in_voxel_window(other)) continue;
        uvec2 adjacent = lamp_data[bounce_index(other)];
        if (!corner_is_open(adjacent.x, other & 1)) continue;
        weight += 1.0;
        sum += bounce_response(adjacent, kernel);
    }
    return sum / weight;
}

#endif
