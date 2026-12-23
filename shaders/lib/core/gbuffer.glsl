#ifndef KV_GBUFFER
#define KV_GBUFFER

// Packing and unpacking for colortex3 (RGBA16):
//   xy: oct-encoded geometric face normal
//   z:  (materialId << 8) | quantizedPomDepth
//   w:  (maskFill4 << 12) | (reliefVisibility8 << 4) | emissionLevel4
float packFaceMeta(int materialId, float pomDist) {
    return (float(materialId) * 256.0 + round(clamp(pomDist, 0.0, 1.0) * 255.0)) / 65535.0;
}

float packSourceMeta(float emission, float visibility, float maskFill) {
    return (round(emission * 15.0) + 16.0 * round(visibility * 255.0)
            + 4096.0 * ceil(15.0 * clamp(maskFill, 0.0, 1.0)))
           / 65535.0;
}

int unpackSurfaceId(vec4 faceMeta) {
    return int(round(faceMeta.z * 65535.0)) >> 8;
}

float unpackPomDist(vec4 faceMeta) {
    return float(uint(round(faceMeta.z * 65535.0)) & 255u) / 255.0;
}

float unpackEmissionLevel(vec4 faceMeta) {
    return float(int(round(faceMeta.w * 65535.0)) & 15) / 15.0;
}

float unpackReliefVisibility(vec4 faceMeta) {
    return float((int(round(faceMeta.w * 65535.0)) >> 4) & 255) / 255.0;
}

float unpackMaskFill(vec4 faceMeta) {
    return float(int(round(faceMeta.w * 65535.0)) >> 12) / 15.0;
}

#endif
