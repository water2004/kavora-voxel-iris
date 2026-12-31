#ifndef KV_CLOUD_MIPS
#define KV_CLOUD_MIPS
// Raw custom textures expose only level zero. Each authored mip has a
// one-texel periodic border. The mip tail is stacked along the final axis.
uniform sampler2D iceFields;
uniform sampler3D billowTex;
// The sum of all interior levels is 2 * side - 1. Two border
// texels per level must be included in the stride between fields.
const int ice_max_mip = 10;
const int ice_side = 1 << ice_max_mip;
const int ice_stride = 2 * ice_side - 1 + 2 * (ice_max_mip + 1);
const int billow_max_mip = 7;
const int billow_side = 1 << billow_max_mip;
const int billow_stride = 2 * billow_side - 1 + 2 * (billow_max_mip + 1);

vec4 fetch_ice_mip(vec3 uv, int mip_level) {
    const vec2 extent = vec2(ice_side + 2, 2 * ice_stride);
    float size = float(ice_side >> mip_level);
    float start = uv.z * float(ice_stride) + float(2 * ice_side) - 2.0 * size + float(2 * mip_level);
    vec2 pixel = fract(uv.xy) * size + vec2(1.0, start + 1.0);
    return textureLod(iceFields, pixel / extent, 0.0);
}

vec4 sample_ice_field(vec3 uv, float lod) {
    int mip_level = clamp(int(lod), 0, ice_max_mip);
    vec4 finer_sample = fetch_ice_mip(uv, mip_level);
    if (mip_level == ice_max_mip || lod <= 0.0) return finer_sample;
    return mix(finer_sample, fetch_ice_mip(uv, mip_level + 1), fract(lod));
}

vec4 fetch_billow_mip(vec3 uv, int mip_level) {
    const vec3 extent = vec3(billow_side + 2, billow_side + 2, billow_stride);
    float size = float(billow_side >> mip_level);
    float first_slice = float(2 * billow_side + 1) - 2.0 * size + float(2 * mip_level);
    vec3 texel = fract(uv) * size + vec3(1.0, 1.0, first_slice);
    return textureLod(billowTex, texel / extent, 0.0);
}

vec4 sample_billow_noise(vec3 uv, float lod) {
    int mip_level = clamp(int(lod), 0, billow_max_mip);
    vec4 finer_sample = fetch_billow_mip(uv, mip_level);
    if (mip_level == billow_max_mip || lod <= 0.0) return finer_sample;
    return mix(finer_sample, fetch_billow_mip(uv, mip_level + 1), fract(lod));
}
#endif
