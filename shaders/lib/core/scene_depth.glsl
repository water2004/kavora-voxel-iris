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
// colortex5 stores transparent surface metadata (oct-encoded normal, material, emission, sky light).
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
    return project_point(vxViewProjInv, scene_ndc(screen_uv, depth));
}
#endif

// Use the same depth sample to decide visibility and reconstruct position.
// Voxy covers the full viewport even when Iris renders into a subrectangle.
SceneHit scene_hit(vec2 screen_uv, float near_depth, bool front_layer) {
    if (near_depth < 1.0) return SceneHit(reconstruct_world_offset(screen_uv, near_depth), near_depth, true);
#ifdef VOXY
    float depth = front_layer ? textureLod(vxDepthTexTrans, screen_uv, 0.0).r
                              : textureLod(vxDepthTexOpaque, screen_uv, 0.0).r;
    if (depth > 0.0 && depth < 1.0) return SceneHit(distant_position(screen_uv, depth), near_depth, true);
#endif
    return SceneHit(vec3(0.0), near_depth, false);
}

SceneHit opaque_hit(vec2 screen_uv) {
    return scene_hit(screen_uv, textureLod(depthtex1, scene_texture_uv(screen_uv), 0.0).r, false);
}

float front_depth(vec2 screen_uv) {
    return textureLod(depthtex0, scene_texture_uv(screen_uv), 0.0).r;
}

SceneHit front_hit(vec2 screen_uv, float sampled_depth) {
    return scene_hit(screen_uv, sampled_depth, true);
}

SceneHit front_hit(vec2 screen_uv) {
    return front_hit(screen_uv, front_depth(screen_uv));
}

InterfaceLayer visible_interface(ivec2 pixel, float near_depth) {
    return unpack_interface(texelFetch(colortex5, pixel, 0), near_depth < 1.0);
}
#endif
