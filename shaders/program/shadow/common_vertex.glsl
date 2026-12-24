#include "/lib/light/shadow_projection.glsl"
// Shared vertex setup for all shadow-map passes (both terrain and non-terrain).
// Transforms vertices into the sun/moon shadow camera's space and applies non-linear
// shadow-map distortion so nearby blocks get much higher shadow resolution than distant ones.
#include "/lib/iris/vertex.glsl"
#include "/lib/core/materials.glsl"

// Warps shadow clip-space coordinates so pixels near the player occupy more of the shadow map,
// and compresses Z so tall structures fit inside the shadow depth range without clipping.
void project_shadow_vertex(vec4 shadow_view_pos) {
    gl_Position = projectionMatrix * shadow_view_pos;
    gl_Position.xyz = warp_shadow_position(gl_Position.xyz, shadow_warp_scale(gl_Position.xy));
}
