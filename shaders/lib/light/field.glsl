#ifndef KV_FIELD
#define KV_FIELD
#include "/lib/world/scene.glsl"
#include "/lib/light/probe_grid.glsl"
#include "/lib/light/lamp_cache.glsl"
#include "/lib/light/held_lights.glsl"
float emitterRadius(uint type) {
    return type == KV_SOLID ? 0.46 : type == KV_THIN ? 0.083 : 0.16;
}

// Reserve the entire interpolation footprint of a lamp's own cell
// for direct visibility. A powerful lamp can cast detailed shadows
// beyond this footprint, within the apron covered by nextLamp.
struct DiffuseSupport {
    float outer_squared;
    float inverse_width;
};

DiffuseSupport diffuse_support(float level, uint kind, vec3 tint) {
    const float outer_radius = NEAR_LAMP_RADIUS - 1.0;
    const float inner_radius = 0.5 * NEAR_LAMP_RADIUS;
    float reference = lampIntensity(1.0, inner_radius * inner_radius, true);
    float power = peak(tint) * lampIntensity(level, inner_radius * inner_radius, kind == KV_SOLID);
    float importance = saturate(power / reference);
    const float cell_diagonal_squared = 3.0;
    float inner = mix(cell_diagonal_squared, inner_radius * inner_radius, importance);
    float outer = mix(inner_radius * inner_radius, outer_radius * outer_radius, importance);
    return DiffuseSupport(outer, 1.0 / (outer - inner));
}

vec4 detail_fraction(DiffuseSupport support, vec4 squared_distances) {
    return clamp((support.outer_squared - squared_distances) * support.inverse_width, 0.0, 1.0);
}

// Keep the exact weights of the valid probes. When a surface straddles a
// shadow, the direct solver must replace the same share the probes omitted.
struct LampFootprint {
    ivec3 base;
    vec4 lower;
    vec4 upper;
};

float receiver_fraction(LampFootprint footprint, ivec3 emitter, DiffuseSupport support) {
    vec3 offset = vec3(emitter - footprint.base);
    vec3 lower = offset * offset;
    vec3 upper = (offset - 1.0) * (offset - 1.0);
    vec4 xy = vec4(lower.x, upper.x, lower.x, upper.x) + vec4(lower.yy, upper.yy);
    float fraction = dot(footprint.lower, detail_fraction(support, xy + lower.z))
                     + dot(footprint.upper, detail_fraction(support, xy + upper.z));
    return saturate(fraction);
}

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

uint packEnergy(vec3 radiance) {
    return packUnorm4x8(vec4(sqrt(max(vec3(0.0), radiance)) * 0.5, 0.0));
}

vec3 energy(uint word) {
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

// The two RGB payloads leave two spare bytes for three signed 5-bit components.
uvec2 packDirect(vec3 transmittance, vec3 local, vec3 first_moment) {
    vec3 normalized_moment = clamp(first_moment / max(1e-6, luminance(local)), vec3(-1.0), vec3(1.0));
    uvec3 signed_components = uvec3(ivec3(round(normalized_moment * 15.0))) & 31u;
    uint code = signed_components.x | (signed_components.y << 5u) | (signed_components.z << 10u);
    return uvec2(packUnorm4x8(vec4(transmittance, 0.0)) | (code << 24u), packEnergy(local) | ((code >> 8u) << 24u));
}

vec3 lampMoment(uvec2 probe) {
    int code = int((probe.x >> 24u) | ((probe.y >> 24u) << 8u));
    return vec3(bitfieldExtract(code, 0, 5), bitfieldExtract(code, 5, 5), bitfieldExtract(code, 10, 5)) / 15.0;
}

// The grid stores the mean over 4 pi. Reconstruct the cosine response
// as a blend between isotropic illumination and one dominant direction.
// This preserves unit mean over all normals, including opposed emitters.
vec3 cosineResponse(uvec2 entry, vec3 surface_normal) {
    if ((entry.y & 0xffffffu) == 0u) return vec3(0.0);
    vec3 moment = lampMoment(entry);
    float gain =
        1.0 - min(length(moment), 1.0) + 4.0 * max(0.0, dot(moment, surface_normal)) / max(1.0, length(moment));
    return energy(entry.y) * gain;
}

vec3 probe_lamp_irradiance(ivec3 probe_cell, vec3 surface_normal, vec3 stationary) {
    vec3 combined = cosineResponse(directProbe(gridIndex(probe_cell)), surface_normal);
    return mix(stationary, combined, gridCoverage(probe_cell));
}

vec3 lampIrradiance(ivec3 cell, vec3 surface_normal) {
    vec3 stationary = cosineResponse(lampAt(cell), surface_normal);
    ivec3 probe_cell = cell - gridBase();
    if (!has_moving_lights() || !inGrid(probe_cell)) return stationary;
    return probe_lamp_irradiance(probe_cell, surface_normal, stationary);
}

// Only participating media see the isotropic energy inside an emitter.
// Incoming surface irradiance excludes it, including in secondary hits.
vec3 lampEstimate(ivec3 cell) {
    uvec2 entry = lampAt(cell);
    ivec3 probe_cell = cell - gridBase();
    vec3 incident = energy(entry.y);
    if (has_moving_lights() && inGrid(probe_cell))
        incident = mix(incident, energy(directProbe(gridIndex(probe_cell)).y), gridCoverage(probe_cell));
    return incident + energy(entry.x);
}

vec3 diffuseResponse(uvec2 entry, vec3 kernel) {
    return energy(entry.y) * max(0.0, 1.0 + dot(lampMoment(entry), kernel));
}

// Face stencil rather than diagonal taps through corners. Each adjacent
// octant must also be open at the exact position where the stencil crosses.
vec3 outerIrradiance(ivec3 cell, vec3 kernel) {
    if (!worldContains(cell)) return vec3(0.0);
    ivec3 octant = cell & 1;
    uvec2 center = lampData[bounceIndex(cell)];
    if (!openCorner(center.x, octant)) return vec3(0.0);
    float weight = 3.0;
    vec3 sum = weight * diffuseResponse(center, kernel);
    for (int axis = 0; axis < 3; axis++) {
        ivec3 other = cell;
        other[axis] += 2 * octant[axis] - 1;
        if (!worldContains(other)) continue;
        uvec2 adjacent = lampData[bounceIndex(other)];
        if (!openCorner(adjacent.x, other & 1)) continue;
        weight += 1.0;
        sum += diffuseResponse(adjacent, kernel);
    }
    return sum / weight;
}

#endif
