#include "/lib/core/view.glsl"

#include "/lib/iris/vertex.glsl"

out vec2 texture_uv;
out vec4 vertex_tint;
out vec4 vertex_illumination;

// Overlay draws share clip-space jitter with the opaque depth they test.
vec4 init_forward_vertex() {
    texture_uv = transformed_texture_uv();
    vertex_tint = vaColor;
    vertex_illumination = vec4(1.0);
    vec4 view_position = modelViewMatrix * vec4(vaPosition, 1.0);
    gl_Position = scene_clip_position(projectionMatrix * view_position);
    return view_position;
}
