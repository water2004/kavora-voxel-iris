// Iris custom images have clamp samplers. The horizontal coordinates
// of the material, sun and weather tori need periodic linear filtering.
bvec2 periodic_seams(vec2 texel_position, vec2 size) {
    return greaterThan(abs(texel_position + 0.5 - 0.5 * size), 0.5 * size - 0.5);
}

vec4 sample_periodic_xz(sampler3D field, vec3 uv) {
    vec2 size = vec2(textureSize(field, 0).xy);
    vec2 texel_position = fract(uv.xy) * size - 0.5;
    vec2 texel_fraction = fract(texel_position);
    bvec2 seam = periodic_seams(texel_position, size);
    if (!any(seam)) return textureLod(field, vec3(fract(uv.xy), uv.z), 0.0);
    vec2 lower_uv = (mod(floor(texel_position), size) + 0.5) / size;
    vec2 upper_uv = (mod(floor(texel_position) + 1.0, size) + 0.5) / size;
    return mix(mix(textureLod(field, vec3(lower_uv, uv.z), 0.0),
                   textureLod(field, vec3(upper_uv.x, lower_uv.y, uv.z), 0.0), texel_fraction.x),
               mix(textureLod(field, vec3(lower_uv.x, upper_uv.y, uv.z), 0.0),
                   textureLod(field, vec3(upper_uv, uv.z), 0.0), texel_fraction.x),
               texel_fraction.y);
}

vec4 sample_periodic_xy(sampler2D field, vec2 uv) {
    ivec2 size = textureSize(field, 0);
    vec2 texel_position = fract(uv) * vec2(size) - 0.5;
    if (!any(periodic_seams(texel_position, vec2(size)))) return textureLod(field, fract(uv), 0.0);
    ivec2 base_texel = ivec2(floor(texel_position));
    vec2 texel_fraction = fract(texel_position);
    return mix(mix(texelFetch(field, base_texel & (size - 1), 0),
                   texelFetch(field, (base_texel + ivec2(1, 0)) & (size - 1), 0), texel_fraction.x),
               mix(texelFetch(field, (base_texel + ivec2(0, 1)) & (size - 1), 0),
                   texelFetch(field, (base_texel + 1) & (size - 1), 0), texel_fraction.x),
               texel_fraction.y);
}
