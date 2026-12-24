#ifndef KV_GBUFFER
#define KV_GBUFFER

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
//   z:  (materialId << 8) | quantizedPomDepth
//   w:  (maskFill4 << 12) | (reliefVisibility8 << 4) | emissionLevel4
float packFaceMeta(int material_id, float parallax_depth) {
    return (float(material_id) * 256.0 + round(clamp(parallax_depth, 0.0, 1.0) * 255.0)) / 65535.0;
}

float packSourceMeta(float emission, float visibility, float mask_coverage) {
    return (round(emission * 15.0) + 16.0 * round(visibility * 255.0)
            + 4096.0 * ceil(15.0 * clamp(mask_coverage, 0.0, 1.0)))
           / 65535.0;
}

int unpackSurfaceId(vec4 face_meta) {
    return int(round(face_meta.z * 65535.0)) >> 8;
}

float unpackPomDist(vec4 face_meta) {
    return float(uint(round(face_meta.z * 65535.0)) & 255u) / 255.0;
}

// Lighting consumes all three fields together. Decode the UNORM word once.
struct SurfaceLighting {
    float emission;
    float parallax_visibility;
    float mask_coverage;
};

SurfaceLighting unpack_surface_lighting(vec4 face_meta) {
    uint packed_light = uint(round(face_meta.w * 65535.0));
    return SurfaceLighting(float(packed_light & 15u) / 15.0, float((packed_light >> 4u) & 255u) / 255.0,
                           float(packed_light >> 12u) / 15.0);
}

#endif
