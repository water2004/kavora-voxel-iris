#include "/lib/world/regional_lamps.glsl"

// Look up the receiver's neighbourhood once per fog sample. A half-section
// radius visits at most two sections per axis, regardless of lamp count.
const float fog_lamp_reach = 0.5 * float(section_edge);

// Integrate both the flux and its direction across a radial slice. Using
// the centre direction flips the whole slice from forward to back scatter
// as a point light crosses its midpoint.
void integrate_lamp(vec3 delta, vec3 ray, float width, float spread, vec3 power,
                    inout vec3 energy, inout vec3 moment) {
    float along = dot(delta, ray);
    vec3 lateral = delta - along * ray;
    float offset_squared = dot(lateral, lateral) + spread;
    float offset = sqrt(offset_squared);
    vec2 ends = along + vec2(-0.5, 0.5) * width;
    float angle = atan(width * offset, offset_squared + ends.x * ends.y);
    energy += power * (angle / offset);

    // Antiderivatives of (lateral + ray*t) / (offset² + t²)^(3/2).
    vec2 inverse_range = inversesqrt(offset_squared + ends * ends);
    vec2 cosine = ends * inverse_range;
    vec3 integral = lateral * ((cosine.y - cosine.x) / offset_squared)
                    + ray * (inverse_range.x - inverse_range.y);
    moment += luminance(power) * integral;
}

vec3 regional_scattering(vec3 position, vec3 ray, float width, float anisotropy) {
    float coverage = regional_coverage(position);
    if (coverage <= 0.0) return vec3(0.0);
    vec3 receiver = regional_position(position);
    RegionalSearch search = regional_search(receiver, fog_lamp_reach);
    vec3 energy = vec3(0.0), moment = vec3(0.0);
    ivec3 origin;
    int page;
    while (next_lamp_section(search, origin, page)) {
        uvec2 bricks = vanilla_lamp_bricks[page] | glow_lamp_bricks[page];
        if ((bricks.x | bricks.y) == 0u) continue;
        vec3 section = vec3(origin) - receiver;
        bricks &= section_support(section, fog_lamp_reach);
        while ((bricks.x | bricks.y) != 0u) {
            int index = take_first_bit(bricks);
            vec3 brick = section + vec3(brick_offset_from_bit(index) * brick_edge);
            int brick_index = regional_brick_index(page, index);
            uvec2 source = directory_pair(fog_source_address(brick_index));
            if (source.x == 0u) continue;
            vec4 shape = unpackUnorm4x8(source.y) * float(brick_edge);
            vec3 delta = brick + shape.xyz;
            float radius_squared = dot(delta, delta);
            if (radius_squared >= fog_lamp_reach * fog_lamp_reach) continue;
            float spread = shape.w * shape.w;
            float falloff = 1.0 - radius_squared / (LAMP_RADIUS * LAMP_RADIUS);
            float window = 1.0 - smoothstep(0.25, 1.0, radius_squared / (fog_lamp_reach * fog_lamp_reach));
            vec3 power = lamp_lobe(source.x) * (falloff * falloff * window);
            integrate_lamp(delta, ray, width, spread, power, energy, moment);
        }
    }
    if (peak(energy) <= 0.0) return vec3(0.0);
    return coverage * scatter_lamps(energy / width, moment / max(1e-6, luminance(energy)), ray, anisotropy);
}
