#ifndef KV_GBUFFER
#define KV_GBUFFER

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
