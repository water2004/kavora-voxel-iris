#include "/lib/light/history.glsl"

// Callers already applied camera and wind displacement. Both opaque
// radiance and the irradiance receiver grid follow the previous raster
// jitter, unlike resolved TAA history. Return logical UVs so each caller
// can map them to its own texel grid.
bool previous_projection(vec3 previous_position, out vec2 previous_uv) {
    if (!has_view_history()) return false;
    vec2 previous_jitter_uv = raster_viewports[previous_frame_slot()].jitter_uv;
    vec4 clip = gbufferPreviousProjection * (gbufferPreviousModelView * vec4(previous_position, 1.0));
    if (clip.w <= 0.0) return false;
    previous_uv = clip.xy * (0.5 / clip.w) + 0.5 + previous_jitter_uv;
    return all(lessThan(abs(previous_uv - 0.5), vec2(0.5)));
}
