#ifndef KV_LOBE
#define KV_LOBE
#include "/lib/core/bindings.glsl"
// Persistent optics data shares binding 1 with the exposure meter.
const float sharp_lobe_exponent = 64.0;
const ivec2 brdf_lut_size = ivec2(128, 96);
#ifdef BUILD_LOBES
layout(std430, binding = KV_BIND_OPTICAL_LUT) buffer OpticalResponse {
#else
layout(std430, binding = KV_BIND_OPTICAL_LUT) readonly buffer OpticalResponse {
#endif
    vec4 exposure;
    uvec2 integrated[];
};
#ifndef BUILD_LOBES
vec4 fetch_brdf_integral(ivec2 texel) {
    texel = clamp(texel, ivec2(0), brdf_lut_size - 1);
    uvec2 data = integrated[texel.y * brdf_lut_size.x + texel.x];
    return vec4(unpackHalf2x16(data.x), unpackHalf2x16(data.y));
}

vec4 sample_brdf_integral(float normal_dot_view, float roughness) {
    vec2 lookup_position = vec2(sqrt(saturate(normal_dot_view)), roughness) * brdf_lut_size - 0.5;
    ivec2 base_texel = ivec2(floor(lookup_position));
    vec2 texel_fraction = fract(lookup_position);
    return mix(mix(fetch_brdf_integral(base_texel), fetch_brdf_integral(base_texel + ivec2(1, 0)), texel_fraction.x),
               mix(fetch_brdf_integral(base_texel + ivec2(0, 1)), fetch_brdf_integral(base_texel + 1), texel_fraction.x),
               texel_fraction.y);
}

vec3 reflected_fraction(vec4 integral, vec3 f0) {
    // Return the missing energy of a perfect white conductor as a broad
    // lobe. Two Fresnel events give a conservative tint to that estimate.
    return f0 * integral.x + integral.y + f0 * f0 * max(0.0, 1.0 - integral.x - integral.y);
}

const float mirror_roughness_limit = 0.56;

// Reflection doubles the GGX slope. Combining that angular width with
// the sharp lobe used by the BRDF integral leaves the tail in lighting.
float gloss_core(float roughness) {
    float slope = 2.0 * roughness * roughness;
    return 0.5 * slope * inversesqrt(1.0 + sharp_lobe_exponent * slope * slope);
}

// A rough highlight still has a preferred direction. At grazing angles a
// surface reflects a larger part of the environment into a narrow strip.
// Keep the VNDF integral as the energy budget and redistribute within it.
vec3 mirror_fraction(vec4 integral, vec3 f0, vec3 reflected, float distance_to_eye, float roughness) {
    vec3 specular_energy = f0 * integral.z + integral.w;
    float footprint = render_pixel_span(distance_to_eye);
    float weight = smoothstep(0.005, 0.023, max(specular_energy.r, max(specular_energy.g, specular_energy.b)))
                   * (1.0 - smoothstep(0.05, 0.125, footprint));
    float shoulder = 1.0 - smoothstep(0.31, mirror_roughness_limit, roughness);
    vec3 broad_energy = max(reflected - specular_energy, vec3(0.0));
    return min(reflected, specular_energy + 0.27 * shoulder * broad_energy) * weight * shoulder;
}

#endif
#endif
