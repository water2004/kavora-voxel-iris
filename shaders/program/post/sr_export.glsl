// Super Resolution V3 expects current-to-previous UV offsets without jitter
// and conventional device depth (0 near, 1 far). The mod handles API origins.
layout(location = 0) out vec2 sr_motion;
layout(location = 1) out float sr_depth;
void export_frame(float near_depth, vec2 uv, Reprojection motion) {
    vec2 delta = motion.history_uv - uv;
    // reprojectPixel reconstructs the physical ray through uv-currentJitter().
    // Compare both positions in that same unjittered coordinate system.
    if (!motion.hand) delta += currentJitter();
    sr_motion = motion.in_front ? clamp(delta, vec2(-1.0), vec2(1.0)) : vec2(0.0);
    // A cloud in front of distant terrain follows sky motion, not the hidden surface.
    sr_depth = motion.sky ? 1.0 : near_depth;
#ifdef VOXY
    // Only a Voxy hit needs conversion to the near camera's device depth.
    if (!motion.sky && near_depth >= 1.0) {
        vec4 clip = gbufferProjection * gbufferModelView * vec4(motion.position, 1.0);
        sr_depth = clamp(0.5 + 0.5 * clip.z / max(1e-5, clip.w), 0.0, 1.0);
    }
#endif
}
