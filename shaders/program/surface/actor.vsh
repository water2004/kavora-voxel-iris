#include "/program/surface/common_vertex.glsl"
#include "/lib/iris/tangent.glsl"

// The trim ID comes from item.properties. Set surface emission on this
// draw only. The entity never becomes a terrain lamp.
uniform int currentRenderedItemId;
const int ITEM_ARMOR_TRIM = 80;

void main() {
    vec4 camera_space_pos = init_surface_vertex(vaPosition);
    texture_right_dir_and_flip = world_texture_tangent(gbufferModelViewInverse);
    surface_class = MAT_ENTITY;
    if (currentRenderedItemId == ITEM_ARMOR_TRIM) glow_strength = 1.0;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
