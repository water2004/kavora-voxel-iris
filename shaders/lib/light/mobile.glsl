#include "/lib/light/daylight.glsl"
uniform vec3 heldBlockLightColor, heldBlockLightColor2;

vec3 movingVisibility(vec3 receiver_position, vec3 delta, vec3 light_direction, float radius) {
    vec3 axis = abs(light_direction.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 sample_tangent = normalize(cross(light_direction, axis)) * (0.5 * radius);
    vec3 sample_bitangent = cross(light_direction, sample_tangent);
    vec3 transmittance = vec3(0.0);
    for (int corner_index = 0; corner_index < 4; corner_index++) {
        vec3 sampleDelta = delta + ((corner_index & 1) != 0 ? sample_tangent : -sample_tangent)
                           + (corner_index >= 2 ? sample_bitangent : -sample_bitangent);
        transmittance += lampSegment(receiver_position, sampleDelta, ivec3(-1));
    }
    return transmittance * 0.25;
}

// Probes need one finite segment and an incident first moment. Primary
// surfaces integrate the source footprint and its specular lobe directly.
vec3 movingLight(vec3 receiver_position, vec3 surface_normal, bool probe, Highlight specular_lobe,
                 inout vec3 specular, inout vec3 first) {
    vec3 sum = vec3(0.0);
    if (!has_moving_lights()) return sum;
    for (int hand = 0; hand < 2; hand++) {
        int id = hand == 0 ? heldItemId : heldItemId2;
        float level = opticalLevel(id, float(hand == 0 ? heldBlockLightValue : heldBlockLightValue2)) / 15.0;
        if (level <= 0.0) continue;
        // Iris exposes the two items and the eye transform. Use HeldLights'
        // resting pose when the animated item transform isn't available.
        vec3 forward = -gbufferModelViewInverse[2].xyz;
        vec3 side = gbufferModelViewInverse[0].xyz;
        vec3 rest = 0.5 * forward + side * (hand == 0 ? 0.34 : -0.34) - vec3(0.0, 0.37, 0.0);
        vec3 tint = hand == 0 ? heldBlockLightColor : heldBlockLightColor2;
        vec4 power = vec4(id > 0 ? lampFlux(id) : tint, 0.083);
        vec3 delta = eyePoint() + rest - receiver_position;
        float distance_squared = dot(delta, delta);
        float intensity = lampIntensity(level, distance_squared);
        if (intensity <= 0.0) continue;
        vec3 light_direction = delta * inversesqrt(max(0.000001, distance_squared));
        float factor = probe ? 0.25 : dot(surface_normal, light_direction);
        if (factor <= 0.0) continue;
        vec3 trans = probe ? lampSegment(receiver_position, delta, ivec3(-1))
                           : movingVisibility(receiver_position, delta, light_direction, power.w);
        vec3 source = KV_HELD * power.rgb * intensity * trans;
        sum += source * factor;
        if (probe) first += light_direction * (luminance(source) * factor);
        if (specular_lobe.alpha2 > 0.0)
            specular +=
                source * max(0.0, dot(specular_lobe.normal, light_direction))
                * ggx(specular_lobe, light_direction, power.w * power.w / (distance_squared + power.w * power.w));
    }
    return sum;
}
