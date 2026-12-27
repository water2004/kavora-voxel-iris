#ifndef KV_LAB_PBR
#define KV_LAB_PBR

// Green changes from dielectric reflectance to a metal ID at byte 230.
// Alpha 255 means no emission, so byte 254 is full authored emission.
const uint lab_pbr_first_metal = 230u;
const float lab_pbr_emission_scale = 255.0 / 254.0;

// A specular texel can encode an integer metal ID or the no-emission
// sentinel. Fetch one texel at the requested mip to preserve those bytes.
vec4 sample_specular_map(sampler2D atlas, vec2 texture_uv, float mip) {
    int level = clamp(int(round(mip)), 0, textureQueryLevels(atlas) - 1);
    ivec2 size = textureSize(atlas, level);
    return texelFetch(atlas, clamp(ivec2(texture_uv * size), ivec2(0), size - 1), level);
}

// Raster hits carry UV gradients, while a voxel ray already has a mip.
// Size the footprint in the specular atlas, independently of normal-map
// resolution. Both paths then use the same discrete texel lookup.
vec4 sample_specular_map(sampler2D atlas, vec2 texture_uv, vec2 uv_step_x, vec2 uv_step_y) {
    vec2 specular_size = vec2(textureSize(atlas, 0));
    float texels_per_pixel = max(length(uv_step_x * specular_size), length(uv_step_y * specular_size));
    float specular_mip = log2(max(texels_per_pixel, 1.0));
    return sample_specular_map(atlas, texture_uv, specular_mip);
}

// The red and green bytes are slopes along the texture's U and V axes.
// The blue channel stores ambient occlusion. An absent or invalid map
// leaves the geometric normal and full ambient light intact.
vec3 decode_surface_normal(vec3 sample_rgb, mat3 texture_to_world, out float ambient_occlusion) {
    ambient_occlusion = 1.0;
    vec2 slope = (sample_rgb.xy * 255.0 - 128.0) / 127.0;
    if (dot(texture_to_world[0], texture_to_world[0]) <= 0.5 || dot(slope, slope) >= 1.04)
        return texture_to_world[2];
    ambient_occlusion = sample_rgb.b;
    slope *= KV_NORMAL;
    float height = sqrt(max(0.001, 1.0 - dot(slope, slope)));
    return safeUnit(texture_to_world * vec3(slope, height));
}

// Complex IOR at normal incidence. The albedo tints the reflected
// radiance of a conductor. Unassigned metal codes use the custom F0.
vec3 metalF0(uint code, vec3 tint) {
    const vec3 refractive_indices[8] =
        vec3[8](vec3(2.9114, 2.9497, 2.5845), vec3(0.18299, 0.42108, 1.3734), vec3(1.3456, 0.96521, 0.61722),
                vec3(3.1071, 3.1812, 2.3230), vec3(0.27105, 0.67693, 1.3164), vec3(1.91, 1.83, 1.44),
                vec3(2.3757, 2.0847, 1.8453), vec3(0.15943, 0.14512, 0.13547));
    const vec3 extinction_coefficients[8] =
        vec3[8](vec3(3.0893, 2.9318, 2.767), vec3(3.4242, 2.3459, 1.7704), vec3(7.4746, 6.3995, 5.3031),
                vec3(3.3314, 3.3291, 3.135), vec3(3.6092, 2.6248, 2.2921), vec3(3.51, 3.4, 3.18),
                vec3(4.2655, 3.7153, 3.1365), vec3(3.9291, 3.19, 2.3808));
    if (code > 237u) return tint;
    uint metal_index = code - lab_pbr_first_metal;
    vec3 refractive_index = refractive_indices[metal_index];
    vec3 extinction_coefficient = extinction_coefficients[metal_index];
    return tint
           * ((refractive_index - 1.0) * (refractive_index - 1.0) + extinction_coefficient * extinction_coefficient)
           / ((refractive_index + 1.0) * (refractive_index + 1.0)
              + extinction_coefficient * extinction_coefficient);
}

bool has_specular_map(vec4 specular_sample) {
    return any(greaterThan(specular_sample.rgb, vec3(0.0))) || (specular_sample.a > 0.0 && specular_sample.a < 1.0);
}

#endif
