#include "/program/surface/common_fragment.glsl"
#include "/lib/surface/interface.glsl"

#if (defined(KV_ACTOR) || defined(KV_HAND)) && defined(IRIS_INLINE_GLINT)
#include "/lib/surface/glint.glsl"
/* RENDERTARGETS: 4,5,8 */
layout(location = 2) out vec4 enchant_glint_out;
#define KV_INLINE
#else
/* RENDERTARGETS: 4,5 */
#endif
layout(location = 0) out vec4 transparent_color_out;
layout(location = 1) out vec4 transparent_surface_out;

void main() {
    vec3 flat_face_normal = compute_flat_face_normal();
    vec2 uv_step_x, uv_step_y;
    compute_uv_steps(uv_step_x, uv_step_y);

    vec4 base_color = textureGrad(gtexture, texture_uv, uv_step_x, uv_step_y);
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

    if (base_color.a < 0.001 && material_id != MAT_WATER) discard;
    transparent_color_out = base_color;
    transparent_surface_out = packInterface(octEncode(flat_face_normal), uint(material_id), block_and_sky_light.y, false);
}
