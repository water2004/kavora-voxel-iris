// Raw custom textures expose only level zero. Each authored mip has a
// one-texel periodic border. The mip tail is stacked along the final axis.
uniform sampler2D iceFields;
uniform sampler3D billowTex;
vec4 iceMip(vec3 uv, int mip_level) {
    float size = float(1024 >> mip_level);
    float start = uv.z * 2069.0 + 2048.0 - 2.0 * size + float(2 * mip_level);
    return textureLod(iceFields, (fract(uv.xy) * size + vec2(1.0, start + 1.0)) / vec2(1026.0, 4138.0), 0.0);
}

vec4 iceField(vec3 uv, float lod) {
    int mip_level = clamp(int(lod), 0, 10);
    vec4 finer_sample = iceMip(uv, mip_level);
    if (mip_level == 10 || lod <= 0.0) return finer_sample;
    return mix(finer_sample, iceMip(uv, mip_level + 1), fract(lod));
}

vec4 billowMip(vec3 uv, int mip_level) {
    float size = float(128 >> mip_level);
    vec3 atlas_position = fract(uv) * size + vec3(1.0, 1.0, 257.0 - 2.0 * size + float(2 * mip_level));
    return textureLod(billowTex, atlas_position / vec3(130.0, 130.0, 271.0), 0.0);
}

vec4 billow(vec3 uv, float lod) {
    int mip_level = clamp(int(lod), 0, 7);
    vec4 finer_sample = billowMip(uv, mip_level);
    if (mip_level == 7 || lod <= 0.0) return finer_sample;
    return mix(finer_sample, billowMip(uv, mip_level + 1), fract(lod));
}
