#ifndef KV_SCENE_DEPTH
#define KV_SCENE_DEPTH
#include "/lib/core/view.glsl"
#include "/lib/surface/interface.glsl"

#ifdef VOXY
uniform sampler2D vxDepthTexOpaque, vxDepthTexTrans;
uniform mat4 vxViewProjInv;
#endif
// depthtex0 includes transparent surfaces (water/glass); depthtex1 is opaque geometry only.
uniform sampler2D depthtex0, depthtex1;
// colortex5 stores transparent surface metadata (oct-encoded normal, material_id, sky_light).
uniform sampler2D colortex5;

// A missing hit has depth 1 in both projections. A distant hit has a
// valid position but no near depth. Do not compare the two depth ranges.
struct SceneHit {
    vec3 position;
    float near_depth;
    bool found;
};

#ifdef VOXY
vec3 distant_position(vec2 screen_uv, float depth) {
    return projectPoint(vxViewProjInv, vec3(screen_uv - currentJitter(), depth) * 2.0 - 1.0);
}
#endif

// Use the same depth sample to decide visibility and reconstruct position.
// Voxy covers the full viewport even when Iris renders into a subrectangle.
SceneHit scene_hit(vec2 screen_uv, float near_depth, bool front_layer) {
    if (near_depth < 1.0) return SceneHit(playerPoint(screen_uv, near_depth), near_depth, true);
#ifdef VOXY
    float depth = front_layer ? textureLod(vxDepthTexTrans, screen_uv, 0.0).r
                              : textureLod(vxDepthTexOpaque, screen_uv, 0.0).r;
    if (depth > 0.0 && depth < 1.0) return SceneHit(distant_position(screen_uv, depth), near_depth, true);
#endif
    return SceneHit(vec3(0.0), near_depth, false);
}

SceneHit opaque_hit(vec2 screen_uv) {
    return scene_hit(screen_uv, textureLod(depthtex1, sceneUV(screen_uv), 0.0).r, false);
}

float front_depth(vec2 screen_uv) {
    return textureLod(depthtex0, sceneUV(screen_uv), 0.0).r;
}

SceneHit front_hit(vec2 screen_uv, float sampled_depth) {
    return scene_hit(screen_uv, sampled_depth, true);
}

SceneHit front_hit(vec2 screen_uv) {
    return front_hit(screen_uv, front_depth(screen_uv));
}

InterfaceLayer visible_interface(ivec2 pixel, float near_depth) {
    vec4 layer = texelFetch(colortex5, pixel, 0);
    uint code = uint(round(layer.z * 65535.0));
    // A nearer vanilla solid can hide Voxy water without overwriting its metadata.
    if ((code & DISTANT_INTERFACE) != 0u && near_depth < 1.0) return InterfaceLayer(vec2(0.0), MAT_NONE, 0.0);
    return InterfaceLayer(layer.xy, int(code & 255u), layer.w);
}

// The SSGI filter compares positive axial depths. Ray tests use negative camera Z.
float camera_z(float depth) {
    float ndc_z = depth * 2.0 - 1.0;
    return (gbufferProjectionInverse[2].z * ndc_z + gbufferProjectionInverse[3].z)
           / (gbufferProjectionInverse[2].w * ndc_z + gbufferProjectionInverse[3].w);
}

// Both contact shadows and SSGI exclude the sky and the near hand depth range.
bool opaque_trace_depth(vec2 screen_uv, out float surface_z) {
    float depth = textureLod(depthtex1, sceneUV(screen_uv), 0.0).r;
    if (depth >= 1.0 || depth < 0.56) return false;
    surface_z = camera_z(depth);
    return true;
}
#endif
