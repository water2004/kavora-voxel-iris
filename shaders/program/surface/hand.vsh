#include "/program/surface/common_vertex.glsl"
#include "/lib/iris/tangent.glsl"

void main() {
    vec4 camera_space_pos = init_surface_vertex(vaPosition);
    texture_right_dir_and_flip = world_texture_tangent(gbufferModelViewInverse);
    surface_class = MAT_HAND;
    gl_Position = projectionMatrix * camera_space_pos;
    // Native TAA resolves the transparent hand in a single frame.
#if !defined(KV_TRANSLUCENT_HAND) || defined(KV_UPSCALE)
    gl_Position = sceneClip(gl_Position);
#endif
}
