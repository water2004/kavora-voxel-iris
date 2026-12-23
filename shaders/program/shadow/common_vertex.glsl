#include "/lib/light/shadow_projection.glsl"
// Shared vertex setup for all shadow-map passes (both terrain and non-terrain).
// Transforms vertices into the sun/moon shadow camera's space and applies non-linear
// shadow-map distortion so nearby blocks get much higher shadow resolution than distant ones.
#include "/lib/iris/vertex.glsl"
#include "/lib/core/materials.glsl"

out vec2 texture_uv;
out vec4 vertex_color;
flat out int material_id;

// Transforms a vertex into shadow camera space and fills the shared outputs.
// Returns the vertex position in shadow camera space so terrain.vsh can derive world-space coordinates.
vec4 init_shadow_vertex(vec3 local_pos) {
    texture_uv = transformed_texture_uv();
    vertex_color = vaColor;
    material_id = MAT_NONE;
    return modelViewMatrix * vec4(local_pos, 1.0);
}

// Warps shadow clip-space coordinates so pixels near the player occupy more of the shadow map,
// and compresses Z so tall structures fit inside the shadow depth range without clipping.
void project_shadow_vertex(vec4 shadow_view_pos) {
    gl_Position = projectionMatrix * shadow_view_pos;
    gl_Position.xyz = warp_shadow_position(gl_Position.xyz, shadow_warp_scale(gl_Position.xy));
}
