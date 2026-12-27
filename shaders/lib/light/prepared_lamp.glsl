#ifndef KV_PREPARED_LAMP
#define KV_PREPARED_LAMP
#include "/lib/light/lamp_geometry.glsl"
#include "/lib/light/lamp_cache.glsl"

// Reserve the entire interpolation footprint of a lamp's own cell
// for direct visibility. A powerful lamp can cast detailed shadows
// beyond this footprint, within the apron covered by nextLamp.
struct DiffuseSupport {
    float outer_squared;
    float inverse_width;
};

DiffuseSupport diffuse_support(float level, float radius, vec3 tint) {
    const float outer_radius = NEAR_LAMP_RADIUS - 1.0;
    const float inner_radius = 0.5 * NEAR_LAMP_RADIUS;
    float reference = lampIntensity(1.0, inner_radius * inner_radius, panel_radius);
    float power = peak(tint) * lampIntensity(level, inner_radius * inner_radius, radius);
    float importance = saturate(power / reference);
    const float cell_diagonal_squared = 3.0;
    float inner = mix(cell_diagonal_squared, inner_radius * inner_radius, importance);
    float outer = mix(inner_radius * inner_radius, outer_radius * outer_radius, importance);
    return DiffuseSupport(outer, 1.0 / (outer - inner));
}

// All parts of a block share their radius, tint and division of energy
// between the field, near shading and extended shadows.
struct PreparedLamp {
    BlockLamp source;
    DiffuseSupport support;
    float extended;
};

// Only cells named by the current emitter masks are ever read. A direct
// cell address avoids a second lookup and needs no fixed light limit.
int lamp_record(ivec3 cell) {
    const int first_record = bounceBase + cellCount / 8;
    return first_record + 6 * flatten(cell.xzy, extent.xz);
}

float prepare_lamp(ivec3 cell, uvec2 voxel) {
    BlockLamp lamp = block_lamp(voxel);
    DiffuseSupport support = diffuse_support(lamp.level, lamp.shape.radius, lamp.tint);
    float extended = extended_share(lamp.level, lamp.shape.radius, lamp.tint);
    int address = lamp_record(cell);
    lampData[address] = floatBitsToUint(lamp.shape.center.xy);
    lampData[address + 1] = floatBitsToUint(vec2(lamp.shape.center.z, lamp.shape.radius));
    lampData[address + 2] = floatBitsToUint(lamp.tint.xy);
    lampData[address + 3] = floatBitsToUint(vec2(lamp.tint.z, lamp.level));
    lampData[address + 4] = floatBitsToUint(vec2(support.outer_squared, support.inverse_width));
    uint aperture = (lamp.parts << 3u) | uint(lamp.shape.axis - cube_aperture);
    lampData[address + 5] = uvec2(floatBitsToUint(extended), aperture);
    return extended;
}

PreparedLamp prepared_lamp(ivec3 cell) {
    int address = lamp_record(cell);
    vec4 shape = uintBitsToFloat(uvec4(lampData[address], lampData[address + 1]));
    vec4 emission = uintBitsToFloat(uvec4(lampData[address + 2], lampData[address + 3]));
    vec2 support = uintBitsToFloat(lampData[address + 4]);
    uvec2 flags = lampData[address + 5];
    LampGeometry geometry = LampGeometry(shape.xyz, shape.w, int(flags.y & 7u) + cube_aperture);
    BlockLamp lamp = BlockLamp(geometry, emission.w, emission.rgb, flags.y >> 3u);
    return PreparedLamp(lamp, DiffuseSupport(support.x, support.y), uintBitsToFloat(flags.x));
}
#endif
