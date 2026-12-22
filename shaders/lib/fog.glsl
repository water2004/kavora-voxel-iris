// Before composite writes the HDR frame its read side is free. Tile 8x6
// radial slices into it. Clamp samples to the actual used part on odd sizes.
#ifdef KV_FOG_COMPUTE
layout(rgba16f) uniform image2D colorimg7;
#else
uniform sampler2D colortex7;
#endif
const int fogSteps = 48;
ivec2 fogCells() { return max(ivec2(1), ivec2(renderSize())/KV_FOG_PIXEL); }
ivec2 fogTile(int i) { return ivec2(i&7, i>>3); }

float fogOctaves() {
#ifdef KV_END
    if (isEyeInWater != 1) return 7.0;
#endif
    return 5.0;
}
float fogRange(float bin) { return 4.0*(exp2((fogOctaves()/float(fogSteps))*bin)-1.0); }
float fogLayer(float range) { return (float(fogSteps)/fogOctaves())*log2(1.0+range*0.25); }

#ifndef KV_FOG_COMPUTE
vec4 fogSlice(vec2 xy, int i) {
    if (i<0) return vec4(0.0, 0.0, 0.0, 1.0);
    vec2 size = fogCells();
    vec2 p = vec2(fogTile(i)) + clamp(xy*size, vec2(0.5), size-0.5)/size;
    return textureLod(colortex7, p*size/vec2(textureSize(colortex7, 0)), 0.0);
}

vec4 fogAt(vec2 uv, float range) {
    float layer = clamp(fogLayer(range), 0.0, float(fogSteps));
    int i = min(int(layer), fogSteps-1);
    return mix(fogSlice(uv, i-1), fogSlice(uv, i), layer-float(i));
}
#endif
