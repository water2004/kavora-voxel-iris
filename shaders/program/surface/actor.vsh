#include "/program/surface/common_vertex.glsl"
#include "/lib/iris/tangent.glsl"

uniform int currentRenderedItemId;
flat out int item_mapping;

void main() {
    vec4 camera_space_pos = init_surface_vertex(vaPosition);
    texture_right_dir_and_flip = world_texture_tangent(gbufferModelViewInverse);
    surface_class = MAT_ENTITY;
    item_mapping = currentRenderedItemId;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
