#include "/lib/core/gbuffer.glsl"
#include "/program/surface/common_fragment.glsl"
#include "/lib/surface/lab_pbr.glsl"
uniform sampler2D normals, specular;
uniform float alphaTestRef;

layout(location = 0) out vec4 color_and_corner_shadow_out;
layout(location = 1) out vec4 normal_and_light_out;
layout(location = 2) out vec4 material_pbr_out;
layout(location = 3) out vec4 extra_surface_data_out;

// Surface-specific entry points supply tint, vertex AO and whether
// this draw has the sprite bounds required for height tracing.
#include "/program/surface/relief.glsl"

void write_opaque_surface(vec4 tint, float vertex_occlusion, bool trace_height, vec4 overlay) {
    vec3 flat_face_normal = compute_flat_face_normal();
    vec3 texture_right_dir = safeUnit(texture_right_dir_and_flip.xyz
                                      - dot(texture_right_dir_and_flip.xyz, flat_face_normal) * flat_face_normal);
    // Iris encodes the sign relative to T cross N, with V increasing down the sprite.
    mat3 texture_to_world_basis =
        mat3(texture_right_dir,
             safeUnit(cross(texture_right_dir, flat_face_normal)) * sign(texture_right_dir_and_flip.w),
             flat_face_normal);

    vec2 uv_step_x, uv_step_y;
    compute_uv_steps(uv_step_x, uv_step_y);

    vec3 parallax_wall_normal = vec3(0.0);
    float parallax_self_shadow = 1.0;
    float parallax_depth_distance = 0.0;
    vec2 parallax_shifted_uv = texture_uv;
    if (trace_height) {
        parallax_shifted_uv = relief(texture_uv, texture_to_world_basis, uv_step_x, uv_step_y, parallax_wall_normal,
                                     parallax_self_shadow, parallax_depth_distance);
    }

    vec4 base_color =
        apply_surface_tint(textureGrad(gtexture, parallax_shifted_uv, uv_step_x, uv_step_y), tint, overlay);
    if (base_color.a < max(0.01, alphaTestRef)) discard;

    vec4 normal_map_sample = textureGrad(normals, parallax_shifted_uv, uv_step_x, uv_step_y);
    // Metal IDs and emission sentinels must survive sampler filtering.
    vec2 pbr_texture_size = vec2(textureSize(specular, 0));
    float screen_pixel_size_in_texture =
        max(length(uv_step_x * pbr_texture_size), length(uv_step_y * pbr_texture_size));
    float mip_level = log2(max(screen_pixel_size_in_texture, 1.0));
    vec4 pbr_texture_sample = sample_specular_map(specular, parallax_shifted_uv, mip_level);
    float corner_shadow;
    vec3 detailed_normal = decode_surface_normal(normal_map_sample.rgb, texture_to_world_basis, corner_shadow);
    if (dot(parallax_wall_normal, parallax_wall_normal) > 0.0) {
        detailed_normal = safeUnit(mix(detailed_normal, parallax_wall_normal, KV_PARALLAX_SIDE));
    }
    corner_shadow *= vertex_occlusion;

    color_and_corner_shadow_out = vec4(base_color.rgb, corner_shadow);
    normal_and_light_out = vec4(octEncode(detailed_normal), block_and_sky_light);
    material_pbr_out = pbr_texture_sample;
    extra_surface_data_out =
        vec4(octEncode(flat_face_normal), packFaceMeta(material_id, parallax_depth_distance),
             packSourceMeta(glow_strength, parallax_self_shadow, glowing_area_ratio_of_texture));
}
