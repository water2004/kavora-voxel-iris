#include "/lib/core/view.glsl"

#include "/lib/iris/vertex.glsl"
#include "/lib/iris/lightmap.glsl"

// The inverse transpose keeps normals perpendicular under non-uniform scaling.
uniform mat3 normalMatrix;
in vec3 vaNormal;

// Interpolated outputs passed to the opaque and transparent fragment programs.
out vec2 texture_uv;
out vec2 block_and_sky_light;
out vec4 vertex_color;
out vec3 face_normal, pos_relative_to_camera;
out vec4 texture_right_dir_and_flip;

// Flat outputs passed to the fragment shader (constant across the whole face, no interpolation).
flat out vec2 block_texture_center_uv, block_texture_half_size_uv;
flat out int material_id;
flat out float glow_strength;
flat out float glowing_area_ratio_of_texture;

// Runs the shared coordinate, UV, light, color, normal, and clip-position setup for any surface vertex.
void init_surface_vertex(vec3 local_pos) {
    vec4 camera_space_pos = modelViewMatrix * vec4(local_pos, 1.0);
    pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    texture_uv = transformed_texture_uv();
    block_and_sky_light = vertex_light_levels();
    vertex_color = vaColor;
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    face_normal = safeUnit(normal_to_world_axes * vaNormal);
    texture_right_dir_and_flip = vec4(0.0);
    material_id = 1;
    block_texture_center_uv = vec2(0.0);
    block_texture_half_size_uv = vec2(0.0);
    glow_strength = 0.0;
    glowing_area_ratio_of_texture = 0.0;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}

// Transforms the vertex's texture +U direction into world axes and preserves the +1/-1 flip sign.
void set_texture_right_dir(vec4 raw_tangent) {
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    texture_right_dir_and_flip = vec4(safeUnit(normal_to_world_axes * raw_tangent.xyz), raw_tangent.w);
}
