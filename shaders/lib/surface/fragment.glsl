#include "/lib/core/view.glsl"
uniform sampler2D gtexture;
uniform vec4 entityColor;

in vec2 texture_uv, block_and_sky_light;
in vec4 vertex_color;
in vec3 face_normal, pos_relative_to_camera;
in vec4 texture_right_dir_and_flip;
flat in vec2 block_texture_center_uv, block_texture_half_size_uv;
flat in int material_id;
flat in float glow_strength;
flat in float glowing_area_ratio_of_texture;

vec3 compute_flat_face_normal() {
    vec3 n = length(face_normal) > 0.1
        ? normalize(face_normal)
        : safeUnit(cross(dFdx(pos_relative_to_camera), dFdy(pos_relative_to_camera)));
    if (dot(n, pos_relative_to_camera) > 0.0) n = -n;
    return n;
}

void compute_uv_steps(out vec2 uv_step_x, out vec2 uv_step_y) {
    uv_step_x = dFdx(texture_uv);
    uv_step_y = dFdy(texture_uv);
#ifdef KV_UPSCALE
    // Keep the source texture footprint tied to the resolved pixel grid.
    uv_step_x *= sceneScale().x;
    uv_step_y *= sceneScale().y;
#endif
}
