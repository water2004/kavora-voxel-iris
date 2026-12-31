#include "/program/surface/common_vertex.glsl"

void main() {
    vec4 view_position = init_surface_vertex(vaPosition);
    gl_Position = scene_clip_position(projectionMatrix * view_position);
}
