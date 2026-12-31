// Before composite writes the HDR frame its read side is free. Tile 8x6
// radial slices into it. Clamp samples to the actual used part on odd sizes.
#ifdef KV_FOG_COMPUTE
layout(rgba16f) uniform image2D colorimg7;
#else
uniform sampler2D colortex7;
#endif
const int fogSteps = 48;
ivec2 fogCells() {
    return max(ivec2(1), ivec2(render_extent()) / KV_FOG_PIXEL);
}

ivec2 fogTile(int slice_index) {
    return ivec2(slice_index & 7, slice_index >> 3);
}

float fogOctaves() {
    return is_end && isEyeInWater != 1 ? 7.0 : 5.0;
}

float fogRange(float bin) {
    return 4.0 * (exp2((fogOctaves() / float(fogSteps)) * bin) - 1.0);
}

float fogLayer(float range) {
    return (float(fogSteps) / fogOctaves()) * log2(1.0 + range * 0.25);
}

#ifndef KV_FOG_COMPUTE
vec4 fogSlice(vec2 xy, int slice_index) {
    if (slice_index < 0) return vec4(0.0, 0.0, 0.0, 1.0);
    vec2 size = fogCells();
    vec2 atlas_position = vec2(fogTile(slice_index)) + clamp(xy * size, vec2(0.5), size - 0.5) / size;
    return textureLod(colortex7, atlas_position * size / vec2(textureSize(colortex7, 0)), 0.0);
}

vec4 fogAt(vec2 uv, float range) {
    float layer = clamp(fogLayer(range), 0.0, float(fogSteps));
    int slice_index = min(int(layer), fogSteps - 1);
    return mix(fogSlice(uv, slice_index - 1), fogSlice(uv, slice_index), layer - float(slice_index));
}
#endif
