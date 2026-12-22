#ifndef KV_VIEWPORT
#define KV_VIEWPORT
uniform float viewWidth, viewHeight;

// Iris keeps the shared depth buffer and its G-buffer attachments at
// display size. The scene occupies the lower left of these textures.
// World-space samples and reprojections always use logical UVs in [0,1].
vec2 displaySize() { return vec2(viewWidth, viewHeight); }
#ifdef KV_UPSCALE
uniform vec2 SRScaledViewportSize;
vec2 renderSize() { return SRScaledViewportSize; }
vec2 sceneScale() { return renderSize()/displaySize(); }
#else
vec2 renderSize() { return displaySize(); }
vec2 sceneScale() { return vec2(1.); }
#endif
vec2 sceneUV(vec2 uv) { return uv*sceneScale(); }
vec2 pixelSize() { return 1./renderSize(); }

#ifdef KV_SR_JITTER
uniform vec2 SRJitterOffset;
#endif
vec2 jitter(int frame) {
#ifdef KV_SR_JITTER
    return SRJitterOffset;
#elif defined(KV_PACK_TAA)
    const vec2 sequence[8] = vec2[8](vec2(.5, .333333), vec2(.25, .666667), vec2(.75, .111111),
        vec2(.125, .444444), vec2(.625, .777778), vec2(.375, .222222), vec2(.875, .555556), vec2(.0625, .888889));
    return sequence[frame&7]-vec2(.4453125, .5);
#else
    return vec2(0.);
#endif
}
vec2 currentJitter() { return jitter(frameCounter)*pixelSize(); }

vec4 sceneClip(vec4 clip) {
    clip.xy += 2.*currentJitter()*clip.w;
#ifdef KV_UPSCALE
    clip.xy = (clip.xy+clip.w)*sceneScale()-clip.w;
#endif
    return clip;
}
#endif
