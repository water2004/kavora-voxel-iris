#ifndef KV_HELD_LIGHTS
#define KV_HELD_LIGHTS
#include "/lib/surface/emission.glsl"
#include "/lib/core/cell.glsl"
uniform int heldBlockLightValue, heldBlockLightValue2, heldItemId, heldItemId2;
// Inventory contents persist in spectator mode even though the hands and
// the player have left the scene. Gate every light consumer at the source.
uniform bool isSpectator;
float held_light_level(int hand) {
    if (isSpectator || KV_HELD <= 0.0) return 0.0;
    int mapping = hand == 0 ? heldItemId : heldItemId2;
    int vanilla_level = hand == 0 ? heldBlockLightValue : heldBlockLightValue2;
    if (vanilla_level <= 0) return item_light_level(mapping);
    return emitted_light_level(block_material(terrain_class(mapping)), float(vanilla_level)) / 15.0;
}

bool has_moving_lights() {
    return held_light_level(0) > 0.0 || held_light_level(1) > 0.0;
}

uniform vec3 heldBlockLightColor, heldBlockLightColor2;

vec4 held_source(int hand) {
    float level = held_light_level(hand);
    if (level <= 0.0) return vec4(0.0);
    int mapping = hand == 0 ? heldItemId : heldItemId2;
    vec3 tint = hand == 0 ? heldBlockLightColor : heldBlockLightColor2;
    return vec4(KV_HELD * (has_material_mapping(mapping) ? mapped_lamp_flux(block_material(mapping)) : tint), level);
}

vec3 held_offset(int hand) {
    vec3 forward = -gbufferModelViewInverse[2].xyz;
    vec3 side = gbufferModelViewInverse[0].xyz;
    return 0.5 * forward + side * (hand == 0 ? 0.34 : -0.34) - vec3(0.0, 0.37, 0.0);
}

const float HELD_LIGHT_RADIUS = filament_radius;
struct HeldLight {
    vec3 to_light;
    vec3 direction;
    vec3 radiance;
    float distance_squared;
};

// Iris exposes the item and eye transform, but no animated item transform.
// Both the camera and probes use the same resting position in voxel space.
bool held_light_at(int hand, vec3 receiver, out HeldLight light) {
    vec4 source = held_source(hand);
    if (source.w <= 0.0) return false;
    light.to_light = eye_in_grid() + held_offset(hand) - receiver;
    light.distance_squared = dot(light.to_light, light.to_light);
    float intensity = lamp_intensity(source.w, light.distance_squared, HELD_LIGHT_RADIUS);
    if (intensity <= 0.0) return false;

    light.radiance = source.rgb * intensity;
    light.direction = light.to_light * inversesqrt(max(0.000001, light.distance_squared));
    return true;
}
#endif
