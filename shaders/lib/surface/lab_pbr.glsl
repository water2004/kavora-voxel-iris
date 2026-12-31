#ifndef KV_LAB_PBR
#define KV_LAB_PBR
#include "/lib/surface/sprite.glsl"

// Green changes from dielectric reflectance to a metal ID at byte 230.
// Alpha 255 means no emission, so byte 254 is full authored emission.
const uint lab_pbr_first_metal = 230u;
const float lab_pbr_emission_scale = 255.0 / 254.0;

float emission_mask(float alpha) {
    return alpha < 1.0 ? alpha : 0.0;
}

// A specular texel can encode an integer metal ID or the no-emission
// sentinel. Fetch one texel at the requested mip to preserve those bytes.
vec4 sample_specular_map(sampler2D atlas, vec2 texture_uv, float mip, out int level) {
    level = clamp(int(round(mip)), 0, textureQueryLevels(atlas) - 1);
    ivec2 size = textureSize(atlas, level);
    return texelFetch(atlas, clamp(ivec2(texture_uv * size), ivec2(0), size - 1), level);
}

// Integrate the covered paint in linear light. The G-buffer holds only
// one emission factor, so preserve the luminance of paint times mask.
// Keep the point-sampled finish bytes even at a metal boundary.
float painted_emission(sampler2D specular_atlas, sampler2D albedo_atlas, vec2 uv, vec2 span,
                       AtlasSprite sprite, int level, float point_alpha) {
    ivec2 size = textureSize(specular_atlas, level);
    vec2 pixel = uv * size;
    vec2 offset = fract(pixel - 0.5) - 0.5;
    vec2 width = clamp(span * size, 1e-6, 1.0);
    if (all(greaterThanEqual(abs(offset), 0.5 * width))) return point_alpha;
    vec2 lower_edge, upper_edge;
    sprite_texel_bounds(sprite, vec2(size), lower_edge, upper_edge);
    ivec2 first = clamp(ivec2(lower_edge), ivec2(0), size - 1);
    ivec2 last = clamp(ivec2(upper_edge) - 1, first, size - 1);
    ivec2 corner = ivec2(floor(pixel - 0.5));
    vec2 upper = clamp(0.5 + offset / width, 0.0, 1.0);
    vec4 weights = vec4(1.0 - upper.x, upper.x, 1.0 - upper.x, upper.x)
                 * vec4(1.0 - upper.yy, upper.yy);
    bool paired = level < textureQueryLevels(albedo_atlas) && textureSize(albedo_atlas, level) == size;
    float energy = 0.0, paint_sum = 0.0;
    for (int sample_index = 0; sample_index < 4; ++sample_index) {
        float weight = weights[sample_index];
        if (weight == 0.0) continue;
        ivec2 delta = ivec2(sample_index & 1, sample_index >> 1);
        ivec2 texel = clamp(corner + delta, first, last);
        if (paired) {
            vec4 paint = texelFetch(albedo_atlas, texel, level);
            weight *= paint.a * dot(paint.rgb * paint.rgb, vec3(0.2126, 0.7152, 0.0722));
        }
        energy += weight * emission_mask(texelFetch(specular_atlas, texel, level).a);
        paint_sum += weight;
    }
    return min(254.0 / 255.0, energy / max(1e-10, paint_sum));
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
    return safe_normalize(texture_to_world * vec3(slope, height));
}

// Complex IOR at normal incidence. The albedo tints the reflected
// radiance of a conductor. Unassigned metal codes use the custom F0.
vec3 metal_reflectance(uint code, vec3 tint) {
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
