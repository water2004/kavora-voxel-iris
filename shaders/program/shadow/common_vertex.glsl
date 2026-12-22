// Shared vertex setup for all shadow-map passes (both terrain and non-terrain).
// Transforms vertices into the sun/moon shadow camera's space and applies non-linear
// shadow-map distortion so nearby blocks get much higher shadow resolution than distant ones.
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix = mat4(1.0);

in vec3 vaPosition;
in vec2 vaUV0;
in vec4 vaColor;

out vec2 texture_uv;
out vec4 vertex_color;
flat out int material_id;

// Transforms a vertex into shadow camera space and fills the shared outputs.
// Returns the vertex position in shadow camera space so terrain.vsh can derive world-space coordinates.
vec4 init_shadow_vertex(vec3 local_pos) {
    vec4 shadow_view_pos = modelViewMatrix * vec4(local_pos, 1.0);
    gl_Position = projectionMatrix * shadow_view_pos;
    texture_uv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vertex_color = vaColor;
    material_id = 0;
    return shadow_view_pos;
}

// Warps shadow clip-space coordinates so pixels near the player occupy more of the shadow map,
// and compresses Z so tall structures fit inside the shadow depth range without clipping.
void apply_shadow_distortion() {
    float distortion = 0.16 + 0.84 * length(gl_Position.xy);
    gl_Position.xy /= distortion;
    gl_Position.z *= 0.35;
}
