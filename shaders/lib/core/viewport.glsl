#ifndef KV_VIEWPORT
#define KV_VIEWPORT
uniform int frameCounter;
uniform float viewWidth, viewHeight;

// The raster viewport, held lights and wind all use the same frame parity.
int current_frame_slot() {
    return frameCounter & 1;
}

int previous_frame_slot() {
    return 1 - current_frame_slot();
}

// Iris keeps the shared depth buffer and G-buffer attachments at full display size.
// When Super Resolution upscaling is active, the rendered scene occupies only the lower-left
// sub-rectangle of those textures, while logical UVs always stay in [0, 1].
vec2 displaySize() {
    return vec2(viewWidth, viewHeight);
}
#ifdef KV_UPSCALE
uniform vec2 SRScaledViewportSize;
vec2 renderSize() {
    return SRScaledViewportSize;
}

vec2 sceneScale() {
    return renderSize() / displaySize();
}
#else
vec2 renderSize() {
    return displaySize();
}

vec2 sceneScale() {
    return vec2(1.0);
}
#endif
// Converts a logical [0, 1] UV into the physical texture UV inside the active render sub-rectangle.
vec2 sceneUV(vec2 logical_uv) {
    return logical_uv * sceneScale();
}

// Size of one rendered pixel in logical UV units.
vec2 pixelSize() {
    return 1.0 / renderSize();
}

float screen_edge_support(vec2 screen_uv, float fade_pixels) {
    vec2 edge_pixels = min(screen_uv, 1.0 - screen_uv) * renderSize();
    return smoothstep(0.0, fade_pixels, min(edge_pixels.x, edge_pixels.y));
}

float screen_edge_support(vec2 screen_uv) {
    return screen_edge_support(screen_uv, 2.0);
}

#ifdef KV_SR_JITTER
uniform vec2 SRJitterOffset;
#endif
// SR supplies only the current raster offset. Earlier offsets must come from frame history.
vec2 current_jitter_pixels() {
#ifdef KV_SR_JITTER
    return SRJitterOffset;
#elif defined(KV_PACK_TAA)
    const vec2 halton_8[8] =
        vec2[8](vec2(0.5, 0.333333), vec2(0.25, 0.666667), vec2(0.75, 0.111111), vec2(0.125, 0.444444),
                vec2(0.625, 0.777778), vec2(0.375, 0.222222), vec2(0.875, 0.555556), vec2(0.0625, 0.888889));
    return halton_8[frameCounter & 7] - vec2(0.4453125, 0.5);
#else
    return vec2(0.0);
#endif
}

// Current frame's sub-pixel jitter in logical UV units.
vec2 current_jitter_uv() {
    return current_jitter_pixels() * pixelSize();
}

// Applies sub-pixel jitter and optional upscaler viewport scaling to clip-space gl_Position.
// Multiplying jitter by 2.0 * clip.w ensures that after hardware xyz/w divide it shifts by exactly 1 pixel fraction.
vec4 sceneClip(vec4 clip_pos) {
    clip_pos.xy += 2.0 * current_jitter_uv() * clip_pos.w;
#ifdef KV_UPSCALE
    clip_pos.xy = (clip_pos.xy + clip_pos.w) * sceneScale() - clip_pos.w;
#endif
    return clip_pos;
}
#endif
