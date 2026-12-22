// Super Resolution V3 expects current-to-previous UV offsets without jitter
// and conventional device depth (0 near, 1 far). The mod handles API origins.
layout(location = 0) out vec2 srMotion;
layout(location = 1) out float srDepth;
void exportFrame(ivec2 p, vec2 uv, Reprojection motion) {
    vec2 delta = motion.historyUV-uv;
    // reprojectPixel reconstructs the physical ray through uv-currentJitter().
    // Compare both positions in that same unjittered coordinate system.
    if (!motion.tracked) delta += currentJitter();
    srMotion = motion.inFront ? clamp(delta, vec2(-1.0), vec2(1.0)) : vec2(0.0);
    // A cloud in front of distant terrain follows sky motion, not the hidden surface.
    srDepth = motion.sky ? 1.0 : texelFetch(depthtex0, p, 0).r;
#ifdef VOXY
    if (srDepth >= 1.0 && !motion.sky) {
        vec4 clip = gbufferProjection*gbufferModelView*vec4(motion.position, 1.0);
        srDepth = clamp(0.5+0.5*clip.z/max(1e-5, clip.w), 0.0, 1.0);
    }
#endif
}
