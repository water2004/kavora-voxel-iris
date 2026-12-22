#ifndef KV_DIMENSIONS
#define KV_DIMENSIONS
#include "/lib/core/view.glsl"
#include "/lib/surface/interface.glsl"
#ifdef VOXY
uniform sampler2D vxDepthTexOpaque, vxDepthTexTrans;
uniform mat4 vxViewProjInv;
#endif
uniform sampler2D depthtex0, depthtex1;
uniform sampler2D colortex5;
struct InterfaceLayer {
    vec2 normal;
    int material;
    float sky;
};
InterfaceLayer interfaceAt(vec2 coord) {
    // Never interpolate material IDs, including on the reduced cloud lattice.
    ivec2 size = ivec2(renderSize());
    ivec2 p = clamp(ivec2(coord*vec2(size)), ivec2(0), size-1);
    vec4 raw = texelFetch(colortex5, p, 0);
    uint code = uint(round(raw.z*65535.0));
    // Voxy writes during terrain cutout. Later solids can cover its
    // surface without touching colortex5. Match the depth choice below.
    if ((code&DISTANT_INTERFACE) != 0u && texelFetch(depthtex0, p, 0).r<1.0)
        return InterfaceLayer(vec2(0.0), 0, 0.0);
    return InterfaceLayer(raw.xy, int(code&255u), raw.w);
}
bool surfaceAt(vec2 coord, bool front, out vec3 point) {
    float z = front?textureLod(depthtex0, sceneUV(coord), 0.0).r:textureLod(depthtex1, sceneUV(coord), 0.0).r;
    if (z<1.0) {
        point = playerPoint(coord, z);
        return true;
    }
#ifdef VOXY
    z = front?textureLod(vxDepthTexTrans, coord, 0.0).r:textureLod(vxDepthTexOpaque, coord, 0.0).r;
    if (z<1.0 && z>0.0) {
        point = projectPoint(vxViewProjInv, vec3(coord-currentJitter(), z)*2.0-1.0);
        return true;
    }
#endif
    point = vec3(0.0);
    return false;
}
#endif
