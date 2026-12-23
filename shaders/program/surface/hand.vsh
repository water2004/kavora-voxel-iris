#include "/program/surface/common_vertex.glsl"
#include "/lib/iris/tangent.glsl"

void main() {
    vec4 camera_space_pos = init_surface_vertex(vaPosition);
    texture_right_dir_and_flip = world_texture_tangent(gbufferModelViewInverse);
    material_id = MAT_HAND;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
