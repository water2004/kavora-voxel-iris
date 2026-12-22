#include "/lib/surface/vertex.glsl"

void main() {
    mat3 normal_to_world_axes;
    vec4 camera_space_pos = init_surface_vertex(vaPosition, normal_to_world_axes);
    material_id = 32;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
