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
vec2 display_extent() {
    return vec2(viewWidth, viewHeight);
}
#ifdef KV_UPSCALE
uniform vec2 SRScaledViewportSize;
vec2 render_extent() {
    return SRScaledViewportSize;
}

vec2 viewport_scale() {
    return render_extent() / display_extent();
}
#else
vec2 render_extent() {
    return display_extent();
}

vec2 viewport_scale() {
    return vec2(1.0);
}
#endif

// Full-sized Iris attachments use the active subrectangle. Voxy and
// resolved output textures still take the original logical UV.
vec2 scene_texture_uv(vec2 logical_uv) {
    return logical_uv * viewport_scale();
}

vec2 render_pixel_uv() {
    return 1.0 / render_extent();
}

float screen_edge_support(vec2 screen_uv, float fade_pixels) {
    vec2 edge_pixels = min(screen_uv, 1.0 - screen_uv) * render_extent();
    return smoothstep(0.0, fade_pixels, min(edge_pixels.x, edge_pixels.y));
}

float screen_edge_support(vec2 screen_uv) {
    return screen_edge_support(screen_uv, 2.0);
}

// SR supplies only the current offset. The prior sample belongs to frame history.
// Voxy compiles its offset as an isolated expression in voxy_config.glsl.
// Keep the eight positions and their centroid in sync there.
#ifdef KV_SR_JITTER
uniform vec2 SRJitterOffset;
#endif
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

vec2 current_jitter_uv() {
    return current_jitter_pixels() * render_pixel_uv();
}

// Jitter is measured in render pixels. Apply it before scaling the
// viewport, while one UV unit spans the full logical frame.
vec4 scene_clip_position(vec4 clip_position) {
    clip_position.xy += 2.0 * current_jitter_uv() * clip_position.w;
#ifdef KV_UPSCALE
    clip_position.xy = (clip_position.xy + clip_position.w) * viewport_scale() - clip_position.w;
#endif
    return clip_position;
}
#endif
