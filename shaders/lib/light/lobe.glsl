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
vec4 integratedAt(ivec2 p) {
    p = clamp(p, ivec2(0), lobeSize-1);
    uvec2 data = integrated[p.y*lobeSize.x+p.x];
    return vec4(unpackHalf2x16(data.x), unpackHalf2x16(data.y));
}
vec4 lobe(float nv, float roughness) {
    vec2 q = vec2(sqrt(saturate(nv)), roughness)*lobeSize-0.5;
    ivec2 i = ivec2(floor(q));
    vec2 f = fract(q);
    return mix(mix(integratedAt(i), integratedAt(i+ivec2(1, 0)), f.x),
               mix(integratedAt(i+ivec2(0, 1)), integratedAt(i+1), f.x), f.y);
}
vec3 reflectedFraction(vec4 integral, vec3 f0) {
    // Return the missing energy of a perfect white conductor as a broad
    // lobe. Two Fresnel events give a conservative tint to that estimate.
    return f0*integral.x+integral.y+f0*f0*max(0.0, 1.0-integral.x-integral.y);
}

// A rough highlight still has a preferred direction. At grazing angles a
// surface reflects a larger part of the environment into a narrow strip.
// Keep the VNDF integral as the energy budget and redistribute within it.
vec3 sharpFraction(vec4 integral, vec3 f0, float dist, float roughness) {
    vec3 k = f0*integral.z+integral.w;
    float footprint = 2.0*dist*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
    float weight = smoothstep(0.005, 0.023, max(k.r, max(k.g, k.b)))*(1.0-smoothstep(0.05, 0.125, footprint));
    float shoulder = 1.0-smoothstep(0.31, 0.56, roughness);
    vec3 energy = reflectedFraction(integral, f0);
    return min(energy, k+0.27*shoulder*max(energy-k, vec3(0.0)))*weight*shoulder;
}


#endif
#endif
