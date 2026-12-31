#include "/program/surface/common_fragment.glsl"
#include "/lib/surface/interface.glsl"

layout(location = 0) out vec4 transparent_color_out;
layout(location = 1) out vec4 transparent_surface_out;

void write_transparent_surface(vec4 tint, vec4 overlay) {
    int material_id = block_material(surface_class);
    vec3 flat_face_normal = compute_flat_face_normal();
    vec2 uv_step_x, uv_step_y;
    compute_uv_steps(uv_step_x, uv_step_y);

    vec4 base_color = apply_surface_tint(textureGrad(gtexture, texture_uv, uv_step_x, uv_step_y), tint, overlay);
    // In a window alpha describes the printed rim, not a hole in the dielectric.
    if (base_color.a < 0.001 && !is_water_material(material_id) && !is_window_glass(material_id)) discard;
    transparent_color_out = base_color;
    transparent_surface_out =
        pack_interface(encode_octahedral(flat_face_normal), uint(material_id), block_and_sky_light.y, false, glow_strength);
}
