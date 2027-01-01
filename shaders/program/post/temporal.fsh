#include "/program/post/motion.glsl"
uniform sampler2D colortex7;
in vec2 uv;
#ifdef KV_SR
#include "/program/post/sr_export.glsl"
#endif

// Upscaling consumes reprojection directly. Only a native-resolution
// draw writes the pack history in colortex10.
#ifdef KV_UPSCALE
/* RENDERTARGETS: 16,17 */
#elif defined(KV_SR)
// Frame generation alone consumes motion and depth but leaves TAA to the pack.
/* RENDERTARGETS: 16,17,10 */
layout(location = 2) out vec4 resolved;
#else
/* RENDERTARGETS: 10 */
layout(location = 0) out vec4 resolved;
#endif

#ifndef KV_UPSCALE
uniform sampler2D colortex8;
#include "/lib/temporal/history.glsl"
#if defined(KV_PACK_TAA) && KV_DEBUG == 0
#include "/program/post/taa.glsl"
#endif
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec4 current = texelFetch(colortex7, pixel, 0);
    SceneHit front = front_hit(uv);
    Reprojection motion = reproject_pixel(pixel, uv, current.a, front);
#ifdef KV_SR
    export_frame(front.near_depth, uv, motion);
#endif
#ifndef KV_UPSCALE
    // The held layer and its background have different motion. The
    // composed colour cannot serve as a history sample for either.
    if (current.a == TRANSLUCENT_HAND_TAG) {
        resolved = vec4(current.rgb, FORWARD_HISTORY);
        return;
    }
    float coverage = texelFetch(colortex8, pixel, 0).a;
    float history = encode_history(motion.position, motion.sky, motion.actor, motion.foliage, coverage);
    vec3 color = current.rgb;
#if defined(KV_PACK_TAA) && KV_DEBUG == 0
    color = accumulate_color(pixel, current, motion, coverage, history);
#endif
    resolved = vec4(color, history);
#endif
}
