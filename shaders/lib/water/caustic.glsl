#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/water/medium.glsl"

// Periodic flux on eight horizontal receiving planes. Factor out a flat
// interface's translation, so depth filtering follows the refracted ray.
const float FOCUS_DEPTH = 4.0;
const float FOCUS_WIND = 0.56;
const float FOCUS_SCALE = 4096.0;
vec2 deflection(vec2 slope, vec3 light, vec3 bent) {
    vec3 wave_normal = normalize(vec3(-slope.x, 1.0, -slope.y));
    vec3 refracted_direction = refract(-light, wave_normal, WATER_ETA);
    return refracted_direction.xz / max(0.25, -refracted_direction.y) + bent.xz / bent.y;
}

// Scatter into integer packets. The filter writes a second plane of
// float bits so the next frame can clear the packets independently.
const int focusCells = 128 * 128 * 8;
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WATER_FOCUS) buffer WaterFocus {
    uint packets[];
};
float filteredFocus(int sample_index) {
    return uintBitsToFloat(packets[focusCells + sample_index]);
}

void storeFocus(int sample_index, float value) {
    packets[focusCells + sample_index] = floatBitsToUint(value);
}

int focusIndex(ivec3 cell) {
    return (cell.x & 127) + 128 * ((cell.y & 127) + 128 * cell.z);
}
