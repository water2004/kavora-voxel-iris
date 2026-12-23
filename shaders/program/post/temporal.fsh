#include "/lib/core/scene_depth.glsl"
#include "/lib/world/directory.glsl"
#include "/lib/light/held_lights.glsl"
#include "/lib/cloud/state.glsl"
uniform sampler2D colortex3, colortex7, colortex8, colortex9, colortex10, colortex11;
#include "/program/post/motion.glsl"
#include "/lib/temporal/history.glsl"
in vec2 uv;
#ifdef KV_SR
#include "/program/post/sr_export.glsl"
#endif

// Only the attachment list depends on who owns temporal reconstruction.
#if defined(KV_UPSCALE) && defined(KV_SSGI)
/* RENDERTARGETS: 16,17,18 */
layout(location = 2) out float previous_range;
#elif defined(KV_UPSCALE)
/* RENDERTARGETS: 16,17 */
#elif defined(KV_SR)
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
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec4 current = texelFetch(colortex7, pixel, 0);
    SceneHit front = scene_hit(uv, front_depth(uv), true);
    Reprojection motion = reprojectPixel(pixel, uv, current.a, front);
#ifdef KV_SR
    export_frame(front.near_depth, uv, motion);
#endif
#if !defined(KV_UPSCALE) || defined(KV_SSGI)
    float coverage = texelFetch(colortex8, pixel, 0).a;
    float history = encode_history(motion.position, motion.sky, motion.actor, coverage);
#ifdef KV_UPSCALE
    previous_range = max(0.0, history);
#else
    vec3 color = current.rgb;
#if defined(KV_PACK_TAA) && KV_DEBUG == 0
    color = accumulate_color(pixel, current, motion, coverage);
#endif
    resolved = vec4(color, history);
#endif
#endif
}
