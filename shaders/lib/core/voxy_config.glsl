#include "/lib/core/viewport_options.glsl"
{
    "version": 1,
    "opaqueDrawBuffers": [0, 1, 2, 3],
    "translucentDrawBuffers": [4, 5],
    "excludeLodsFromVanillaDepth": true,
    "blending": "off",
#ifdef KV_UPSCALE
    "renderScale": [SR_RENDER_SCALE_FACTOR],
    "useViewportDims": true,
    "uniforms": ["SRScaledViewportSize", "SRJitterOffset"],
#ifdef KV_SR_JITTER
    "taaOffset": "{ return 2.*SRJitterOffset/SRScaledViewportSize; }",
#endif
#else
    "uniforms": ["frameCounter", "viewWidth", "viewHeight"],
#ifdef KV_PACK_TAA
    "taaOffset": "{ const vec2 jitter_sequence[8] = vec2[8](vec2(.5, .333333), vec2(.25, .666667), vec2(.75, .111111), vec2(.125, .444444), vec2(.625, .777778), vec2(.375, .222222), vec2(.875, .555556), vec2(.0625, .888889)); return 2.*(jitter_sequence[frameCounter&7]-vec2(.4453125, .5))/vec2(viewWidth, viewHeight); }",
#endif
#endif
    "samplers": []
}
