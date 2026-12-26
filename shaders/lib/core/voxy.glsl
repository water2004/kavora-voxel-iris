#include "/lib/surface/interface.glsl"
#include "/lib/surface/emitter_material.glsl"
#include "/lib/core/gbuffer.glsl"
// Voxy emits faces in Y, Z, X order. Store the same octahedral normal
// and light levels as the Iris terrain program before any scene lighting.
layout(location = 0) out vec4 kvAlbedo;
layout(location = 1) out vec4 kvSurface;
#ifndef KV_TRANSPARENT
layout(location = 2) out vec4 kvSpecular;
layout(location = 3) out vec4 kvFace;
#endif
void voxy_emitFragment(VoxyFragmentParameters fragment_data) {
    const vec2 axis[6] =
        vec2[6](vec2(0.5, 0.0), vec2(0.5, 1.0), vec2(1.0), vec2(0.5), vec2(0.0, 0.5), vec2(1.0, 0.5));
    vec2 encoded_normal = axis[fragment_data.face];
    vec2 lightmap_uv = clamp((fragment_data.lightMap - 1.0 / 32.0) * (16.0 / 15.0), 0.0, 1.0);
    uint id = (fragment_data.customId > 0u && fragment_data.customId < 256u)
                  ? uint(block_material(int(fragment_data.customId))) : uint(MAT_DEFAULT);
    vec4 tinted_color = fragment_data.sampledColour * fragment_data.tinting;
#ifdef KV_TRANSPARENT
    kvAlbedo = tinted_color;
    kvSurface = packInterface(encoded_normal, id, lightmap_uv.y, true);
#else
    kvAlbedo = vec4(tinted_color.rgb, 1.0);
    kvSurface = vec4(encoded_normal, pack_block_and_corner(lightmap_uv.x, 1.0), lightmap_uv.y);
    kvSpecular = vec4(0.0, 0.0, 0.0, 1.0);
    int material = int(id);
    float light = defaultMask(material) > 0.0  ? maskLevel(material)
                  : material >= MAT_WARM_LIGHT ? nativeLevel(material, round(lightmap_uv.x * 15.0))
                                               : 0.0;
    kvFace = vec4(encoded_normal, pack_surface_meta(material, 0.0, 1.0, light / 15.0, 0.0, vec2(0.0)));
#endif
}
