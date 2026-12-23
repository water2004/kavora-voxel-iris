#ifndef KV_HELD_LIGHTS
#define KV_HELD_LIGHTS
#include "/lib/core/cell.glsl"
uniform int heldBlockLightValue, heldBlockLightValue2, heldItemId, heldItemId2;
// Inventory contents persist in spectator mode even though the hands and
// the player have left the scene. Gate every light consumer at the source.
uniform bool isSpectator;
float held_light_level(int hand) {
    if (isSpectator || KV_HELD <= 0.0) return 0.0;
    int id = hand == 0 ? heldItemId : heldItemId2;
    int vanilla_level = hand == 0 ? heldBlockLightValue : heldBlockLightValue2;
    return opticalLevel(id, float(vanilla_level)) / 15.0;
}

bool has_moving_lights() {
    return held_light_level(0) > 0.0 || held_light_level(1) > 0.0;
}

uniform vec3 heldBlockLightColor, heldBlockLightColor2;

const float HELD_LIGHT_RADIUS = 0.083;
struct HeldLight {
    vec3 to_light;
    vec3 direction;
    vec3 radiance;
    float distance_squared;
};

// Iris exposes the item and eye transform, but no animated item transform.
// Both the camera and probes use the same resting position in voxel space.
bool held_light_at(int hand, vec3 receiver, out HeldLight light) {
    int id = hand == 0 ? heldItemId : heldItemId2;
    float level = held_light_level(hand);
    if (level <= 0.0) return false;

    vec3 forward = -gbufferModelViewInverse[2].xyz;
    vec3 side = gbufferModelViewInverse[0].xyz;
    vec3 offset = 0.5 * forward + side * (hand == 0 ? 0.34 : -0.34) - vec3(0.0, 0.37, 0.0);
    light.to_light = eyePoint() + offset - receiver;
    light.distance_squared = dot(light.to_light, light.to_light);
    float intensity = lampIntensity(level, light.distance_squared);
    if (intensity <= 0.0) return false;

    vec3 tint = hand == 0 ? heldBlockLightColor : heldBlockLightColor2;
    light.radiance = KV_HELD * (id > 0 ? lampFlux(id) : tint) * intensity;
    light.direction = light.to_light * inversesqrt(max(0.000001, light.distance_squared));
    return true;
}
#endif
