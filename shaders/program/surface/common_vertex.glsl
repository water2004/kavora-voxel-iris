#include "/lib/core/view.glsl"
#include "/lib/core/materials.glsl"

#include "/lib/iris/vertex.glsl"
#include "/lib/iris/lightmap.glsl"

// The inverse transpose keeps normals perpendicular under non-uniform scaling.
uniform mat3 normalMatrix;
in vec3 vaNormal;

// Interpolated outputs passed to the opaque and transparent fragment programs.
out vec2 texture_uv;
out vec2 wind_motion;
out vec2 block_and_sky_light;
out vec4 vertex_color;
out vec3 face_normal, pos_relative_to_camera;
out vec4 texture_right_dir_and_flip;

// Flat outputs passed to the fragment shader (constant across the whole face, no interpolation).
flat out vec2 block_texture_center_uv, block_texture_half_size_uv;
flat out int surface_class;
flat out float glow_strength;
flat out float glowing_area_ratio_of_texture;

// Keep the vertex in view space until any wind displacement has been applied.
vec4 init_surface_vertex(vec3 local_pos) {
    vec4 camera_space_pos = modelViewMatrix * vec4(local_pos, 1.0);
    pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    texture_uv = transformed_texture_uv();
    wind_motion = vec2(0.0);
    block_and_sky_light = vertex_light_levels();
    vertex_color = vaColor;
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    face_normal = safeUnit(normal_to_world_axes * vaNormal);
    texture_right_dir_and_flip = vec4(0.0);
    surface_class = MAT_DEFAULT;
    block_texture_center_uv = vec2(0.0);
    block_texture_half_size_uv = vec2(0.0);
    glow_strength = 0.0;
    glowing_area_ratio_of_texture = 0.0;
    return camera_space_pos;
}
