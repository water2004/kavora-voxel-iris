#include "/lib/core/gbuffer.glsl"
#include "/program/surface/common_fragment.glsl"
#include "/lib/surface/lab_pbr.glsl"
#include "/lib/surface/emission.glsl"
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
    vec3 texture_u = safe_normalize(tangent - dot(tangent, face) * face);
    vec3 texture_v = safe_normalize(cross(texture_u, face)) * sign(tangent_and_sign.w);
    return mat3(texture_u, texture_v, face);
}

// Luminous items keep their actor class for motion and reflections.
// An authored emission mask always takes precedence in surface_emission.
float surface_glow(int item_mapping, vec3 color, vec4 specular_map) {
    const int armor_trim = 80;
    if (item_mapping == armor_trim) return 1.0;
    float level = item_light_level(item_mapping);
    if (level <= 0.0 || has_specular_map(specular_map)) return glow_strength;
    return default_emission_gain(block_material(item_mapping), color * color, level) / actor_emission_scale;
}

void write_opaque_surface(vec4 tint, float vertex_occlusion, bool has_sprite, vec4 overlay, int item_mapping) {
    vec3 flat_face_normal = compute_flat_face_normal();
    mat3 texture_to_world_basis = surface_texture_basis(flat_face_normal, texture_right_dir_and_flip);

    // Use the original face gradients for all maps. Differentiating the
    // displaced UV across a relief wall would select an unrelated mip.
    vec2 uv_step_x, uv_step_y;
    compute_uv_steps(uv_step_x, uv_step_y);

    AtlasSprite sprite = AtlasSprite(block_texture_center_uv, block_texture_half_size_uv);
    ReliefSurface relief = relief_surface(texture_uv, texture_to_world_basis, uv_step_x, uv_step_y, sprite, has_sprite);

    vec4 base_color = apply_surface_tint(textureGrad(gtexture, relief.uv, uv_step_x, uv_step_y), tint, overlay);
    if (base_color.a < max(0.01, alphaTestRef)) discard;

    vec4 normal_map_sample = textureGrad(normals, relief.uv, uv_step_x, uv_step_y);
    vec2 atlas_size = textureSize(specular, 0);
    float pixel_width = max(length(uv_step_x * atlas_size), length(uv_step_y * atlas_size));
    int level;
    vec4 pbr_texture_sample = sample_specular_map(specular, relief.uv, log2(max(1.0, pixel_width)), level);
    if (filter_emission != 0) {
        vec2 span = abs(uv_step_x) + abs(uv_step_y);
        pbr_texture_sample.a = painted_emission(specular, gtexture, relief.uv, span, sprite, level,
                                                pbr_texture_sample.a);
    }
    float material_ao;
    vec3 detailed_normal = decode_surface_normal(normal_map_sample.rgb, texture_to_world_basis, material_ao);
    // The filtered wall vector already includes its subpixel coverage.
    float wall_area = length(relief.wall_normal);
    if (wall_area > 0.0)
        detailed_normal = safe_normalize((1.0 - KV_PARALLAX_SIDE * wall_area) * detailed_normal
                                   + KV_PARALLAX_SIDE * relief.wall_normal);
    float block_and_corner = pack_block_and_corner(block_and_sky_light.x, vertex_occlusion);

    color_and_material_ao = vec4(base_color.rgb, material_ao);
    normal_and_light_out = vec4(encode_octahedral(detailed_normal), block_and_corner,
                                pack_sky_and_relief(block_and_sky_light.y, relief.depression));
    material_pbr_out = pbr_texture_sample;
    float emission = surface_glow(item_mapping, base_color.rgb, pbr_texture_sample);
    vec2 metadata = pack_surface_meta(surface_class, relief.displacement, relief.sun_visibility,
                                      emission, emission_coverage, wind_motion);
    extra_surface_data_out = vec4(encode_octahedral(flat_face_normal), metadata);
}
