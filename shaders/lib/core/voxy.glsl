#include "/lib/surface/interface.glsl"
#include "/lib/surface/emitter_material.glsl"
#include "/lib/core/gbuffer.glsl"
// Voxy emits faces in Y, Z, X order. Store the same octahedral normal
// and light levels as the Iris terrain program before any scene lighting.
#ifdef KV_TRANSPARENT
layout(location = 0) out vec4 transparent_color_out;
layout(location = 1) out vec4 transparent_surface_out;
#else
layout(location = 0) out vec4 color_and_material_ao;
layout(location = 1) out vec4 normal_and_light_out;
layout(location = 2) out vec4 material_pbr_out;
layout(location = 3) out vec4 extra_surface_data_out;
#endif

void voxy_emitFragment(VoxyFragmentParameters fragment_data) {
    const vec2 encoded_face_normals[6] =
        vec2[6](vec2(0.5, 0.0), vec2(0.5, 1.0), vec2(1.0), vec2(0.5), vec2(0.0, 0.5), vec2(1.0, 0.5));
    vec2 encoded_normal = encoded_face_normals[fragment_data.face];
    vec2 lightmap_uv = clamp((fragment_data.lightMap - 1.0 / 32.0) * (16.0 / 15.0), 0.0, 1.0);
    int surface_class = terrain_class(int(fragment_data.customId));
    int material = block_material(surface_class);
    // Voxy supplies illumination at the surface. Only a mapped source can
    // use that value as its own emission level.
    float emitted_level = 0.0;
    if (default_emission_mask(material) > 0.0)
        emitted_level = enhanced_lamp_level(material);
    else if (material >= MAT_WARM_LIGHT)
        emitted_level = vanilla_lamp_level(material, round(lightmap_uv.x * 15.0));
    vec4 tinted_color = fragment_data.sampledColour * fragment_data.tinting;
#ifdef KV_TRANSPARENT
    transparent_color_out = tinted_color;
    transparent_surface_out = pack_interface(encoded_normal, uint(material), lightmap_uv.y, true, emitted_level / 15.0);
#else
    color_and_material_ao = vec4(tinted_color.rgb, 1.0);
    normal_and_light_out = vec4(encoded_normal, pack_block_and_corner(lightmap_uv.x, 1.0),
                                pack_sky_and_relief(lightmap_uv.y, 0.0));
    material_pbr_out = vec4(0.0, 0.0, 0.0, 1.0);
    vec2 metadata = pack_surface_meta(surface_class, 0.0, 1.0, emitted_level / 15.0, 0.0, vec2(0.0));
    extra_surface_data_out = vec4(encoded_normal, metadata);
#endif
}
