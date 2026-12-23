#ifndef KV_LAB_PBR
#define KV_LAB_PBR

// A specular texel can encode an integer metal ID or the no-emission
// sentinel. Fetch one texel at the requested mip to preserve those bytes.
vec4 sample_specular_map(sampler2D atlas, vec2 texture_uv, float mip) {
    int level = clamp(int(round(mip)), 0, textureQueryLevels(atlas) - 1);
    ivec2 size = textureSize(atlas, level);
    return texelFetch(atlas, clamp(ivec2(texture_uv * size), ivec2(0), size - 1), level);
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
#endif
