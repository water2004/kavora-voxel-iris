#include "/lib/light/history.glsl"

// Opaque radiance is stored on last frame's jittered grid.
bool previous_projection(vec3 previous_position, out vec2 previous_uv) {
    if (frameCounter <= 1) return false;
    vec4 previous_viewport = light_viewport[1 - (frameCounter & 1)];
    if (previous_viewport.zw != renderSize()) return false;
    vec4 clip = gbufferPreviousProjection * (gbufferPreviousModelView * vec4(previous_position, 1.0));
    if (clip.w <= 0.0) return false;
    previous_uv = clip.xy * (0.5 / clip.w) + 0.5 + previous_viewport.xy;
    return all(lessThan(abs(previous_uv - 0.5), vec2(0.5)));
}
