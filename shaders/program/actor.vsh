#include "/lib/surface_vertex.glsl"

// Item/armor-trim ID from item.properties for the currently drawn entity item (-1 if unmapped), provided by Iris.
uniform int currentRenderedItemId;
// Per-vertex texture tangent in model space (provided by Iris):
// at_tangent.xyz = direction of texture +U in model space.
// at_tangent.w   = +1 or -1 flip sign used with cross(normal, tangent) to get the texture +V direction.
in vec4 at_tangent;

void main() {
    mat3 normal_to_world_axes;
    vec4 camera_space_pos = init_surface_vertex(vaPosition, normal_to_world_axes);
    texture_right_dir_and_flip = vec4(safeUnit(normal_to_world_axes * at_tangent.xyz), at_tangent.w);
    material_id = 16;
    if (currentRenderedItemId == 80) glow_strength = 1.0;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
