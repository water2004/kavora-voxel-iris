#ifndef KV_GBUFFER
#define KV_GBUFFER
#include "/lib/core/materials.glsl"

// colortex1.z is UNORM16. Keep the interpolated block light and terrain
// corner visibility separate from the material's own small-scale occlusion.
// All sixteen Minecraft light levels are exact multiples of 17 / 255.
float pack_block_and_corner(float block_light, float corner_visibility) {
    vec2 bytes = round(clamp(vec2(block_light, corner_visibility), 0.0, 1.0) * 255.0);
    return (bytes.x + 256.0 * bytes.y) / 65535.0;
}

vec2 unpack_block_and_corner(float encoded) {
    uint word = uint(round(encoded * 65535.0));
    return vec2(word & 255u, word >> 8u) / 255.0;
}

// Packing and unpacking for colortex3 (RGBA16):
//   xy: oct-encoded geometric face normal
//   z:  (materialId << 8) | relief depth
//   w:  (maskFill4 << 12) | (sun visibility << 4) | emissionLevel4
// Foliage has no relief mapping. Its two relief bytes store signed XZ
// displacement instead. A stationary vertex is exactly zero on both axes.
vec2 pack_surface_meta(int material_id, float depth, float visibility, float emission,
                       float mask_coverage, vec2 wind_motion) {
    vec2 detail = round(clamp(vec2(depth, visibility), 0.0, 1.0) * 255.0);
    if (isFoliage(material_id)) detail = 128.0 + round(clamp(wind_motion, -1.0, 1.0) * 127.0);
    float source = round(emission * 15.0) + 4096.0 * ceil(15.0 * clamp(mask_coverage, 0.0, 1.0));
    return vec2(float(material_id) * 256.0 + detail.x, source + 16.0 * detail.y) / 65535.0;
}

int unpackSurfaceId(vec4 face_meta) {
    return int(round(face_meta.z * 65535.0)) >> 8;
}

float unpackPomDist(vec4 face_meta) {
    return float(uint(round(face_meta.z * 65535.0)) & 255u) / 255.0;
}

vec2 unpack_wind_motion(vec4 face_meta) {
    uvec2 words = uvec2(round(face_meta.zw * 65535.0));
    vec2 bytes = vec2(words.x & 255u, (words.y >> 4u) & 255u);
    return (bytes - 128.0) / 127.0;
}

// Lighting consumes all three fields together. Decode the UNORM word once.
struct SurfaceLighting {
    float emission;
    float parallax_visibility;
    float mask_coverage;
};

SurfaceLighting unpack_surface_lighting(vec4 face_meta, int material_id) {
    uint packed_light = uint(round(face_meta.w * 65535.0));
    float visibility = isFoliage(material_id) ? 1.0 : float((packed_light >> 4u) & 255u) / 255.0;
    return SurfaceLighting(float(packed_light & 15u) / 15.0, visibility,
                           float(packed_light >> 12u) / 15.0);
}

#endif
