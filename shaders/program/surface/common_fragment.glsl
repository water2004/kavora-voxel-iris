#include "/lib/core/view.glsl"
uniform sampler2D gtexture;

in vec2 texture_uv, block_and_sky_light;
in vec2 wind_motion;
in vec4 vertex_color;
in vec3 face_normal, pos_relative_to_camera;
in vec4 texture_right_dir_and_flip;
flat in vec2 block_texture_center_uv, block_texture_half_size_uv;
flat in int surface_class;
flat in float glow_strength;
flat in float emission_coverage;
flat in int filter_emission;

// Some vertex formats omit a usable normal. Recover it from position
// derivatives and orient both sides of a thin surface toward the eye.
vec3 compute_flat_face_normal() {
    vec3 face_direction = length(face_normal) > 0.1
                              ? normalize(face_normal)
                              : safe_normalize(cross(dFdx(pos_relative_to_camera), dFdy(pos_relative_to_camera)));
    if (dot(face_direction, pos_relative_to_camera) > 0.0) face_direction = -face_direction;
    return face_direction;
}

void compute_uv_steps(out vec2 uv_step_x, out vec2 uv_step_y) {
    uv_step_x = dFdx(texture_uv);
    uv_step_y = dFdy(texture_uv);
    // Keep the source texture footprint tied to the resolved pixel grid.
    uv_step_x *= viewport_scale().x;
    uv_step_y *= viewport_scale().y;
}

// Iris provides entity damage flashes separately from the per-vertex tint.
// Terrain passes zero overlay and reserves vertex alpha for occlusion.
vec4 apply_surface_tint(vec4 base, vec4 tint, vec4 overlay) {
    vec4 color = base * tint;
    color.rgb = mix(color.rgb, overlay.rgb, overlay.a);
    return color;
}
