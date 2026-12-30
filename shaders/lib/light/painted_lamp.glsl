#include "/lib/world/face_material.glsl"
#include "/lib/light/lamp_geometry.glsl"

// Only a submitted face is known to Iris. Its UVs constrain the two
// tangent axes, never the depth of the lamp. In particular, culling
// the back of a cube must not turn it into a one-sided panel.
LampGeometry painted_aperture(ivec3 cell, uint model, LampGeometry shape) {
    if (shape.axis != bulb_aperture) return shape;
    uvec3 axes = unpack_model_axes(model);
    if (any(equal(axes, uvec3(0u)))) return shape;
    vec3 lower = vec3(findLSB(axes)) / 8.0;
    vec3 extent = vec3(findMSB(axes)) / 8.0 - lower;
    vec3 mass = vec3(0.0), first = vec3(0.0), second = vec3(0.0);
    for (int side = 0; side < 6; ++side) {
        uint reference = directory[face_address(cell, side)];
        if (reference == 0u) continue;
        uvec2 rect = directory_pair(sprite_address(reference & (sprite_slot_count - 1u)));
        uint slot = emission_slot(rect);
        if (slot == emission_mask_capacity) continue;
        uvec2 profile = emission_masks[slot].zw;
        if (profile.x == 0u || profile.y == 0u) continue;

        vec3 normal = vec3(0.0);
        normal[side >> 1] = (side & 1) != 0 ? 1.0 : -1.0;
        vec3 tint, tangent, bitangent;
        decode_face_attributes(reference, normal, tint, tangent, bitangent);
        vec2 span = vec2(dot(abs(tangent), extent), dot(abs(bitangent), extent));
        vec3 paint = unpackUnorm4x8(profile.x).rgb * tint;
        float energy = luminance(paint * paint) * uintBitsToFloat(profile.y) * span.x * span.y;
        vec4 aperture = unpackUnorm4x8(emission_apertures[slot]);
        vec2 offset = (aperture.xy - 0.5) * span;
        vec3 center = tangent * offset.x + bitangent * offset.y;
        vec3 width = abs(tangent * (aperture.z * span.x)) + abs(bitangent * (aperture.w * span.y));
        mass += (1.0 - abs(normal)) * energy;
        first += energy * center;
        second += energy * (center * center + width * width / 12.0);
    }
    if (peak(mass) == 0.0) return shape;
    vec3 offset = first / max(mass, vec3(1e-12));
    vec3 variance = max(vec3(0.0), second / max(mass, vec3(1e-12)) - offset * offset);
    // A uniform square of half-width r has variance r²/3 along each axis.
    float radius = sqrt(3.0 * dot(variance, mass) / dot(mass, vec3(1.0)));
    shape.radius = clamp(radius, filament_radius, shape.radius);
    vec3 center = lower + 0.5 * extent + offset;
    shape.center = clamp(center, vec3(shape.radius), vec3(1.0 - shape.radius));
    return shape;
}
