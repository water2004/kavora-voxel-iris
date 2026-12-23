#include "/program/surface/common_vertex.glsl"

void main() {
    vec4 camera_space_pos = init_surface_vertex(vaPosition);
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
