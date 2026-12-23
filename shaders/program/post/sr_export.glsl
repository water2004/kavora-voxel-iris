// Super Resolution V3 expects current-to-previous UV offsets without jitter
// and conventional device depth (0 near, 1 far). The mod handles API origins.
layout(location = 0) out vec2 sr_motion;
layout(location = 1) out float sr_depth;
void export_frame(ivec2 pixel, vec2 uv, Reprojection motion) {
    vec2 delta = motion.historyUV - uv;
    // reprojectPixel reconstructs the physical ray through uv-currentJitter().
    // Compare both positions in that same unjittered coordinate system.
    if (!motion.tracked) delta += currentJitter();
    sr_motion = motion.inFront ? clamp(delta, vec2(-1.0), vec2(1.0)) : vec2(0.0);
    // A cloud in front of distant terrain follows sky motion, not the hidden surface.
    sr_depth = device_depth(pixel, motion.position, motion.sky);
}
