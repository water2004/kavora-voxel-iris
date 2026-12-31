#include "/program/surface/common_vertex.glsl"
#include "/lib/iris/tangent.glsl"
flat out int item_mapping;

void main() {
    vec4 view_position = init_surface_vertex(vaPosition);
    texture_right_dir_and_flip = world_texture_tangent(gbufferModelViewInverse);
    surface_class = MAT_HAND;
    item_mapping = 0;
    gl_Position = projectionMatrix * view_position;
    // The pack does not accumulate a translucent hand over its moving
    // background. Leave it unjittered unless the upscaler owns the resolve
    // and needs the same viewport transform as the rest of the scene.
#if !defined(KV_TRANSLUCENT_HAND) || defined(KV_UPSCALE)
    gl_Position = scene_clip_position(gl_Position);
#endif
}
