#include "/lib/core/dimensions.glsl"
#include "/lib/light/field.glsl"
#include "/lib/cloud/state.glsl"
uniform sampler2D colortex3, colortex7, colortex8, colortex9, colortex10, colortex11;
#include "/program/post/motion.glsl"
#include "/lib/temporal/history.glsl"
in vec2 uv;
#ifdef KV_SR
#include "/program/post/sr_export.glsl"
#endif

#ifdef KV_UPSCALE
#ifdef KV_SSGI
/* RENDERTARGETS: 16,17,18 */
layout(location = 2) out float previous_range;
#else
/* RENDERTARGETS: 16,17 */
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    float tag = texelFetch(colortex7, pixel, 0).w;
    Reprojection motion = reprojectPixel(pixel, uv, tag);
    export_frame(pixel, uv, motion);
#ifdef KV_SSGI
    float coverage = texelFetch(colortex8, pixel, 0).a;
    previous_range = max(0.0, encode_history(motion.position, motion.sky, motion.actor, coverage));
#endif
}
#else
#ifdef KV_SR
// Frame generation alone consumes motion and depth but leaves TAA to the pack.
/* RENDERTARGETS: 16,17,10 */
layout(location = 2) out vec4 resolved;
#else
/* RENDERTARGETS: 10 */
layout(location = 0) out vec4 resolved;
#endif

// The output contract stays the same when the temporal filter is off.
#if defined(KV_PACK_TAA) && KV_DEBUG == 0
#include "/program/post/taa.glsl"
#else
vec3 accumulate_color(ivec2 pixel, vec4 current, Reprojection motion, float coverage) {
    return current.rgb;
}
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec4 current = texelFetch(colortex7, pixel, 0);
    Reprojection motion = reprojectPixel(pixel, uv, current.a);
    float coverage = texelFetch(colortex8, pixel, 0).a;
#ifdef KV_SR
    export_frame(pixel, uv, motion);
#endif
    vec3 color = accumulate_color(pixel, current, motion, coverage);
    resolved = vec4(color, encode_history(motion.position, motion.sky, motion.actor, coverage));
}
#endif
