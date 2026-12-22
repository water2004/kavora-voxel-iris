#ifndef KV_GBUFFER
#define KV_GBUFFER

// Packing and unpacking for colortex3 (RGBA16):
//   xy: oct-encoded geometric face normal
//   z:  (materialId << 8) | quantizedPomDepth
//   w:  (maskFill4 << 12) | (reliefVisibility8 << 4) | emissionLevel4
float packFaceMeta(int materialId, float pomDist) {
    return (float(materialId) * 256. + round(clamp(pomDist, 0., 1.) * 255.)) / 65535.;
}

float packSourceMeta(float emission, float visibility, float maskFill) {
    return (round(emission * 15.)
          + 16. * round(visibility * 255.)
          + 4096. * ceil(15. * clamp(maskFill, 0., 1.))) / 65535.;
}

int unpackSurfaceId(vec4 faceMeta) {
    return int(round(faceMeta.z * 65535.)) >> 8;
}

float unpackPomDist(vec4 faceMeta) {
    return float(uint(round(faceMeta.z * 65535.)) & 255u) / 255.;
}

float unpackEmissionLevel(vec4 faceMeta) {
    return float(int(round(faceMeta.w * 65535.)) & 15) / 15.;
}

float unpackReliefVisibility(vec4 faceMeta) {
    return float((int(round(faceMeta.w * 65535.)) >> 4) & 255) / 255.;
}

float unpackMaskFill(vec4 faceMeta) {
    return float(int(round(faceMeta.w * 65535.)) >> 12) / 15.;
}

#endif
