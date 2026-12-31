#include "/lib/core/view.glsl"

// Shared vertex setup for forward-rendered objects (particles, translucent entities,
// beacon beams, armor glint, lightning, and basic lines) that render directly into colortex8
// instead of going through the deferred G-buffer.
#include "/lib/iris/vertex.glsl"

out vec2 texture_uv;
out vec4 vertex_tint;
out vec4 vertex_illumination;

// Transforms the vertex into clip space and fills the shared forward outputs.
// Returns the vertex position in camera space for passes that also compute world-space lighting.
vec4 init_forward_vertex() {
    texture_uv = transformed_texture_uv();
    vertex_tint = vaColor;
    vertex_illumination = vec4(1.0);
    vec4 view_position = modelViewMatrix * vec4(vaPosition, 1.0);
    gl_Position = scene_clip_position(projectionMatrix * view_position);
    return view_position;
}
