#include "/lib/view.glsl"
uniform sampler2D gtexture;
uniform sampler2D normals, specular;
uniform float alphaTestRef;
uniform vec4 entityColor;

in vec2 texture_uv, block_and_sky_light;
in vec4 vertex_color;
in vec3 face_normal, pos_relative_to_camera;
in vec4 texture_right_dir_and_flip;
flat in vec2 block_texture_center_uv, block_texture_half_size_uv;
flat in int material_id;
flat in float glow_strength;
flat in float glowing_area_ratio_of_texture;

#if (defined(KV_ACTOR) || defined(KV_HAND)) && defined(IRIS_INLINE_GLINT)
#include "/lib/glint.glsl"
#define KV_INLINE
#endif

#ifdef KV_TRANSPARENT
#include "/lib/interface.glsl"
#ifdef KV_INLINE
/* RENDERTARGETS: 4,5,8 */
layout(location = 2) out vec4 enchant_glint_out;
#else
/* RENDERTARGETS: 4,5 */
#endif
layout(location = 0) out vec4 transparent_color_out;
layout(location = 1) out vec4 transparent_surface_out;
#else
#ifdef KV_INLINE
/* RENDERTARGETS: 0,1,2,3,8 */
layout(location = 4) out vec4 enchant_glint_out;
#else
/* RENDERTARGETS: 0,1,2,3 */
#endif
layout(location = 0) out vec4 color_and_corner_shadow_out;
layout(location = 1) out vec4 normal_and_light_out;
layout(location = 2) out vec4 material_pbr_out;
layout(location = 3) out vec4 extra_surface_data_out;
#endif

#include "/lib/relief.glsl"

void main() {
    vec3 flat_face_normal = length(face_normal) > 0.1
        ? normalize(face_normal)
        : safeUnit(cross(dFdx(pos_relative_to_camera), dFdy(pos_relative_to_camera)));
    if (dot(flat_face_normal, pos_relative_to_camera) > 0.0) flat_face_normal = -flat_face_normal;

    vec3 texture_right_dir = safeUnit(texture_right_dir_and_flip.xyz - dot(texture_right_dir_and_flip.xyz, flat_face_normal) * flat_face_normal);
    // Iris encodes the sign relative to T cross N, with V increasing down the sprite.
    mat3 texture_to_world_basis = mat3(texture_right_dir, safeUnit(cross(texture_right_dir, flat_face_normal)) * sign(texture_right_dir_and_flip.w), flat_face_normal);

    vec2 uv_step_x = dFdx(texture_uv);
    vec2 uv_step_y = dFdy(texture_uv);
#ifdef KV_UPSCALE
    // Keep the source texture footprint tied to the resolved pixel grid.
    uv_step_x *= sceneScale().x;
    uv_step_y *= sceneScale().y;
#endif

    vec3 parallax_wall_normal;
    float parallax_self_shadow, parallax_depth_distance;
    vec2 parallax_shifted_uv = relief(texture_uv, texture_to_world_basis, uv_step_x, uv_step_y, parallax_wall_normal, parallax_self_shadow, parallax_depth_distance);

    vec4 base_color = textureGrad(gtexture, parallax_shifted_uv, uv_step_x, uv_step_y);
#ifdef KV_TERRAIN
    base_color.rgb *= vertex_color.rgb;
#else
    base_color *= vertex_color;
#endif

#ifdef KV_INLINE
    enchant_glint_out = vec4(inlineGlint(), 0.0);
#endif
#if defined(KV_ACTOR) || defined(KV_HAND)
    base_color.rgb = mix(base_color.rgb, entityColor.rgb, entityColor.a);
#endif

#ifdef KV_TRANSPARENT
    if (base_color.a < 0.001 && material_id != MAT_WATER) discard;
    transparent_color_out = base_color;
    transparent_surface_out = packInterface(octEncode(flat_face_normal), uint(material_id), block_and_sky_light.y, false);
#else
    if (base_color.a < max(0.01, alphaTestRef)) discard;

    vec4 normal_map_sample = textureGrad(normals, parallax_shifted_uv, uv_step_x, uv_step_y);
    // Metal IDs and emission sentinels must survive sampler filtering.
    vec2 pbr_texture_size = vec2(textureSize(specular, 0));
    float screen_pixel_size_in_texture = max(length(uv_step_x * pbr_texture_size), length(uv_step_y * pbr_texture_size));
    int mip_level = clamp(int(round(log2(max(screen_pixel_size_in_texture, 1.0)))), 0, textureQueryLevels(specular) - 1);
    ivec2 pbr_mip_size = textureSize(specular, mip_level);
    vec4 pbr_texture_sample = texelFetch(specular, clamp(ivec2(parallax_shifted_uv * pbr_mip_size), ivec2(0), pbr_mip_size - 1), mip_level);

    vec3 detailed_normal = flat_face_normal;
    float corner_shadow = 1.0;
    vec2 normal_map_xy = (normal_map_sample.xy * 255.0 - 128.0) / 127.0;
    if (dot(texture_right_dir, texture_right_dir) > 0.5 && dot(normal_map_xy, normal_map_xy) < 1.04) {
        normal_map_xy *= KV_NORMAL;
        detailed_normal = safeUnit(texture_to_world_basis * vec3(normal_map_xy, sqrt(max(0.001, 1.0 - dot(normal_map_xy, normal_map_xy)))));
        corner_shadow = normal_map_sample.b;
    }
    if (dot(parallax_wall_normal, parallax_wall_normal) > 0.0) {
        detailed_normal = safeUnit(mix(detailed_normal, parallax_wall_normal, KV_PARALLAX_SIDE));
    }
#ifdef KV_TERRAIN
    corner_shadow *= vertex_color.a;
#endif

    color_and_corner_shadow_out = vec4(base_color.rgb, corner_shadow);
    normal_and_light_out = vec4(octEncode(detailed_normal), block_and_sky_light);
    material_pbr_out = pbr_texture_sample;
    extra_surface_data_out = vec4(
        octEncode(flat_face_normal),
        packFaceMeta(material_id, parallax_depth_distance),
        packSourceMeta(glow_strength, parallax_self_shadow, glowing_area_ratio_of_texture)
    );
#endif
}
