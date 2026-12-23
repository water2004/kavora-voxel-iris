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
void voxy_emitFragment(VoxyFragmentParameters f) {
    const vec2 axis[6] = vec2[6](vec2(0.5, 0.0), vec2(0.5, 1.0), vec2(1.0), vec2(0.5), vec2(0.0, 0.5), vec2(1.0, 0.5));
    vec2 n = axis[f.face];
    vec2 lm = clamp((f.lightMap-1.0/32.0)*(16.0/15.0), 0.0, 1.0);
    uint id = (f.customId>0u && f.customId<256u)?f.customId:1u;
    vec4 c = f.sampledColour*f.tinting;
#ifdef KV_TRANSPARENT
    kvAlbedo = c;
    kvSurface = packInterface(n, id, lm.y, true);
#else
    kvAlbedo = vec4(c.rgb, 1.0);
    kvSurface = vec4(n, lm);
    kvSpecular = vec4(0.0, 0.0, 0.0, 1.0);
    int material = int(id);
    float light = defaultMask(material)>0.0 ? maskLevel(material) :
        material >= MAT_WARM_LIGHT ? nativeLevel(material, round(lm.x*15.0)) : 0.0;
    kvFace = vec4(n, packFaceMeta(material, 0.0), packSourceMeta(light / 15.0, 1.0, 0.0));
#endif
}
