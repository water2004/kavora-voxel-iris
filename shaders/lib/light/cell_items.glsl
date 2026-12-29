#ifndef KV_CELL_ITEMS
#define KV_CELL_ITEMS
#include "/lib/light/lamp_geometry.glsl"
#include "/lib/light/lamp_cache.glsl"

const float item_radius = 0.5 * panel_radius;

// One emitter per occupied cell, regardless of the number of rendered
// copies. The light level sorts first, so atomicMax is independent of
// draw order. The low twelve bits hold the X, Y and Z sixteenths.
uint pack_item_lamp(int mapping, bool dropped, vec3 offset) {
    uint level = uint(round(item_light_level(mapping) * 15.0));
    uint material = uint(block_material(mapping));
    uvec3 center = uvec3(round(offset * 16.0));
    return (level << 19u) | (material << 13u) | (uint(dropped) << 12u)
           | (center.z << 8u) | (center.y << 4u) | center.x;
}

vec3 item_lamp_offset(uint record) {
    return vec3((uvec3(record) >> uvec3(0, 4, 8)) & 15u) / 16.0;
}

// The stack's displayed copies rotate about its origin. Keep the same
// light within its footprint, but never retain it without a fresh sample.
uint stable_drop(uint sample_record, uint previous) {
    if ((sample_record >> 12u) != (previous >> 12u)) return sample_record;
    vec3 shift = item_lamp_offset(sample_record) - item_lamp_offset(previous);
    return dot(shift, shift) <= item_radius * item_radius ? previous : sample_record;
}

BlockLamp item_lamp(uint record) {
    float level = float(record >> 19u) / 15.0;
    int material = int((record >> 13u) & 63u);
    bool dropped = (record & (1u << 12u)) != 0u;
    vec3 center = item_lamp_offset(record);
    float radius = dropped || is_panel_light(material) ? item_radius : filament_radius;
    // The shared shadow solver requires a bulb to stay inside its cell.
    center = clamp(center, vec3(radius), vec3(1.0 - radius));
    LampGeometry bulb = LampGeometry(center, radius, bulb_aperture);
    return BlockLamp(bulb, level, KV_ITEM_LIGHTS * mapped_lamp_flux(material), 1u);
}
#endif
