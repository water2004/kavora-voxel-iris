#include "/lib/core/gbuffer.glsl"
#include "/program/surface/common_fragment.glsl"
#include "/lib/surface/lab_pbr.glsl"
uniform sampler2D normals, specular;
uniform float alphaTestRef;

layout(location = 0) out vec4 color_and_material_ao;
layout(location = 1) out vec4 normal_and_light_out;
layout(location = 2) out vec4 material_pbr_out;
layout(location = 3) out vec4 extra_surface_data_out;

// Surface-specific entry points supply tint, vertex AO and whether
// this draw has the sprite bounds required for height tracing.
#include "/program/surface/relief.glsl"

// Interpolation can tilt the tangent out of the face. Project it back
// before using the same texture axes for relief and normal mapping.
// Iris measures the sign of +V against cross(+U, normal).
mat3 surface_texture_basis(vec3 face, vec4 tangent_and_sign) {
    vec3 tangent = tangent_and_sign.xyz;
    vec3 texture_u = safeUnit(tangent - dot(tangent, face) * face);
    vec3 texture_v = safeUnit(cross(texture_u, face)) * sign(tangent_and_sign.w);
    return mat3(texture_u, texture_v, face);
}

void write_opaque_surface(vec4 tint, float vertex_occlusion, bool trace_height, vec4 overlay) {
    vec3 flat_face_normal = compute_flat_face_normal();
    mat3 texture_to_world_basis = surface_texture_basis(flat_face_normal, texture_right_dir_and_flip);

    vec2 uv_step_x, uv_step_y;
    compute_uv_steps(uv_step_x, uv_step_y);

    ReliefSurface relief = relief_surface(texture_uv, texture_to_world_basis, uv_step_x, uv_step_y, trace_height);

    vec4 base_color = apply_surface_tint(textureGrad(gtexture, relief.uv, uv_step_x, uv_step_y), tint, overlay);
    if (base_color.a < max(0.01, alphaTestRef)) discard;

    vec4 normal_map_sample = textureGrad(normals, relief.uv, uv_step_x, uv_step_y);
    // The specular atlas can have its own resolution. Select its mip in
    // texels per resolved pixel, then preserve the discrete LabPBR bytes.
    vec2 specular_size = vec2(textureSize(specular, 0));
    float texels_per_pixel = max(length(uv_step_x * specular_size), length(uv_step_y * specular_size));
    float specular_mip = log2(max(texels_per_pixel, 1.0));
    vec4 pbr_texture_sample = sample_specular_map(specular, relief.uv, specular_mip);
    float material_ao;
    vec3 detailed_normal = decode_surface_normal(normal_map_sample.rgb, texture_to_world_basis, material_ao);
    // The filtered wall vector already includes its subpixel coverage.
    float wall_area = length(relief.wall_normal);
    if (wall_area > 0.0)
        detailed_normal = safeUnit((1.0 - KV_PARALLAX_SIDE * wall_area) * detailed_normal
                                   + KV_PARALLAX_SIDE * relief.wall_normal);
    float block_and_corner = pack_block_and_corner(block_and_sky_light.x, vertex_occlusion);

    color_and_material_ao = vec4(base_color.rgb, material_ao);
    normal_and_light_out = vec4(octEncode(detailed_normal), block_and_corner, block_and_sky_light.y);
    material_pbr_out = pbr_texture_sample;
    vec2 metadata = pack_surface_meta(surface_class, relief.displacement, relief.sun_visibility,
                                      glow_strength, glowing_area_ratio_of_texture, wind_motion);
    extra_surface_data_out = vec4(octEncode(flat_face_normal), metadata);
}
