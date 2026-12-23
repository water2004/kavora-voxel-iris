#ifndef KV_LOBE
#define KV_LOBE
#include "/lib/core/bindings.glsl"
// Persistent optics data shares binding 1 with the exposure meter.
const ivec2 lobeSize = ivec2(128, 96);
#ifdef BUILD_LOBES
layout(std430, binding = KV_BIND_OPTICAL_LUT) buffer OpticalResponse {
#else
layout(std430, binding = KV_BIND_OPTICAL_LUT) readonly buffer OpticalResponse {
#endif
    vec4 exposure;
    uvec2 integrated[];
};
#ifndef BUILD_LOBES
vec4 integratedAt(ivec2 texel) {
    texel = clamp(texel, ivec2(0), lobeSize - 1);
    uvec2 data = integrated[texel.y * lobeSize.x + texel.x];
    return vec4(unpackHalf2x16(data.x), unpackHalf2x16(data.y));
}

vec4 lobe(float normal_dot_view, float roughness) {
    vec2 lookup_position = vec2(sqrt(saturate(normal_dot_view)), roughness) * lobeSize - 0.5;
    ivec2 base_texel = ivec2(floor(lookup_position));
    vec2 texel_fraction = fract(lookup_position);
    return mix(mix(integratedAt(base_texel), integratedAt(base_texel + ivec2(1, 0)), texel_fraction.x),
               mix(integratedAt(base_texel + ivec2(0, 1)), integratedAt(base_texel + 1), texel_fraction.x),
               texel_fraction.y);
}

vec3 reflectedFraction(vec4 integral, vec3 f0) {
    // Return the missing energy of a perfect white conductor as a broad
    // lobe. Two Fresnel events give a conservative tint to that estimate.
    return f0 * integral.x + integral.y + f0 * f0 * max(0.0, 1.0 - integral.x - integral.y);
}

// A rough highlight still has a preferred direction. At grazing angles a
// surface reflects a larger part of the environment into a narrow strip.
// Keep the VNDF integral as the energy budget and redistribute within it.
vec3 sharpFraction(vec4 integral, vec3 f0, float dist, float roughness) {
    vec3 specular_energy = f0 * integral.z + integral.w;
    float footprint = 2.0 * dist * length(gbufferProjectionInverse[1].xyz) / renderSize().y;
    float weight = smoothstep(0.005, 0.023, max(specular_energy.r, max(specular_energy.g, specular_energy.b)))
                   * (1.0 - smoothstep(0.05, 0.125, footprint));
    float shoulder = 1.0 - smoothstep(0.31, 0.56, roughness);
    vec3 energy = reflectedFraction(integral, f0);
    return min(energy, specular_energy + 0.27 * shoulder * max(energy - specular_energy, vec3(0.0))) * weight
           * shoulder;
}

#endif
#endif
