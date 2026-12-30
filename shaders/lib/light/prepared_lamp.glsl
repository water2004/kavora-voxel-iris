#ifndef KV_PREPARED_LAMP
#define KV_PREPARED_LAMP
#include "/lib/light/lamp_geometry.glsl"
#include "/lib/light/lamp_cache.glsl"

// Reserve the entire interpolation footprint of a lamp's own cell
// for direct visibility. A powerful lamp can cast detailed shadows
// beyond this footprint, within the apron covered by next_lamp.
struct DiffuseSupport {
    float outer_squared;
    float inverse_width;
};

DiffuseSupport diffuse_support(float normalized_level, float radius, vec3 tint) {
    const float outer_radius = NEAR_LAMP_RADIUS - 1.0;
    const float inner_radius = 0.5 * NEAR_LAMP_RADIUS;
    float reference = lamp_intensity(1.0, inner_radius * inner_radius, panel_radius);
    float power = peak(tint) * lamp_intensity(normalized_level, inner_radius * inner_radius, radius);
    float importance = saturate(power / reference);
    const float cell_diagonal_squared = 3.0;
    float inner = mix(cell_diagonal_squared, inner_radius * inner_radius, importance);
    float outer = mix(inner_radius * inner_radius, outer_radius * outer_radius, importance);
    return DiffuseSupport(outer, 1.0 / (outer - inner));
}

// For a crowded tile the three shares sum to one. The surface resolves
// near light at the pixel. Projection resolves the extended fraction of
// the remainder. Only the rest belongs in the cached surface lobes.
// In a sparse tile the per-pixel solver can take over all three shares.
vec4 detail_fraction(DiffuseSupport support, vec4 squared_distances) {
    return clamp((support.outer_squared - squared_distances) * support.inverse_width, 0.0, 1.0);
}

// All parts of a block share their radius, tint and division of energy
// between the field, near shading and extended shadows.
struct PreparedLamp {
    BlockLamp source;
    DiffuseSupport support;
    float extended;
};

// Keep each aperture in the same world slot across camera scrolls.
// A newly inspected mask can change lighting without changing the block.
int lamp_record(ivec3 cell) {
    return prepared_lamp_base + pairs_per_lamp * world_slot_index(cell);
}

float prepare_lamp(ivec3 cell, BlockLamp lamp, out bool aperture_changed) {
    DiffuseSupport support = diffuse_support(lamp.normalized_level, lamp.shape.radius, lamp.tint);
    float extended = extended_share(lamp.normalized_level, lamp.shape.radius, lamp.tint);
    int address = lamp_record(cell);
    uvec4 shape = floatBitsToUint(vec4(lamp.shape.center, lamp.shape.radius));
    aperture_changed = shape != uvec4(lamp_data[address], lamp_data[address + 1]);
    lamp_data[address] = shape.xy;
    lamp_data[address + 1] = shape.zw;
    lamp_data[address + 2] = floatBitsToUint(lamp.tint.xy);
    lamp_data[address + 3] = floatBitsToUint(vec2(lamp.tint.z, lamp.normalized_level));
    lamp_data[address + 4] = floatBitsToUint(vec2(support.outer_squared, support.inverse_width));
    uint aperture = (lamp.parts << 3u) | uint(lamp.shape.axis - cube_aperture);
    lamp_data[address + 5] = uvec2(floatBitsToUint(extended), aperture);
    return extended;
}

PreparedLamp prepared_lamp(ivec3 cell) {
    int address = lamp_record(cell);
    vec4 shape = uintBitsToFloat(uvec4(lamp_data[address], lamp_data[address + 1]));
    vec4 emission = uintBitsToFloat(uvec4(lamp_data[address + 2], lamp_data[address + 3]));
    vec2 support = uintBitsToFloat(lamp_data[address + 4]);
    uvec2 flags = lamp_data[address + 5];
    LampGeometry geometry = LampGeometry(shape.xyz, shape.w, int(flags.y & 7u) + cube_aperture);
    BlockLamp lamp = BlockLamp(geometry, emission.w, emission.rgb, flags.y >> 3u);
    return PreparedLamp(lamp, DiffuseSupport(support.x, support.y), uintBitsToFloat(flags.x));
}
#endif
