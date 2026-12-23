#ifndef KV_DIMENSIONS
#define KV_DIMENSIONS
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

struct InterfaceLayer {
    vec2 normal;
    int material;
    float sky;
};

// Reads the transparent surface layer (water, glass, ice) at a logical screen UV without interpolation.
InterfaceLayer interfaceAt(vec2 screen_uv) {
    ivec2 render_dim = ivec2(renderSize());
    ivec2 pixel_xy = clamp(ivec2(screen_uv * vec2(render_dim)), ivec2(0), render_dim - 1);
    vec4 raw_data = texelFetch(colortex5, pixel_xy, 0);
    uint packed_code = uint(round(raw_data.z * 65535.0));
    // Distant Voxy water can be occluded by closer vanilla solids without clearing colortex5.
    if ((packed_code & DISTANT_INTERFACE) != 0u && texelFetch(depthtex0, pixel_xy, 0).r < 1.0) {
        return InterfaceLayer(vec2(0.0), 0, 0.0);
    }
    return InterfaceLayer(raw_data.xy, int(packed_code & 255u), raw_data.w);
}

// Call after surfaceAt has already ruled out sky.
bool is_distant_surface(vec2 screen_uv) {
#ifdef VOXY
    return textureLod(depthtex1, sceneUV(screen_uv), 0.0).r >= 1.0;
#else
    return false;
#endif
}

// Reconstructs the 3D position (relative to camera, world axes) at screen_uv.
// include_transparent = true reads depthtex0 (frontmost surface); false reads depthtex1 (opaque surface behind water).
// Returns false when the pixel is sky (depth == 1.0).
bool surfaceAt(vec2 screen_uv, bool include_transparent, out vec3 pos_relative_to_camera) {
    float depth_val = include_transparent ? textureLod(depthtex0, sceneUV(screen_uv), 0.0).r
                                          : textureLod(depthtex1, sceneUV(screen_uv), 0.0).r;
    if (depth_val < 1.0) {
        pos_relative_to_camera = playerPoint(screen_uv, depth_val);
        return true;
    }
#ifdef VOXY
    depth_val = include_transparent ? textureLod(vxDepthTexTrans, screen_uv, 0.0).r
                                    : textureLod(vxDepthTexOpaque, screen_uv, 0.0).r;
    if (depth_val < 1.0 && depth_val > 0.0) {
        pos_relative_to_camera =
            projectPoint(vxViewProjInv, vec3(screen_uv - currentJitter(), depth_val) * 2.0 - 1.0);
        return true;
    }
#endif
    pos_relative_to_camera = vec3(0.0);
    return false;
}

// Compare a ray to opaque depth in the correct projection for each producer.
bool screenBehind(vec3 ray_position, vec3 projected_point, ivec2 pixel) {
    float surface_depth = texelFetch(depthtex1, pixel, 0).r;
    if (surface_depth < 1.0) return projected_point.z > surface_depth;
#ifdef VOXY
    surface_depth = texelFetch(vxDepthTexOpaque, pixel, 0).r;
    if (surface_depth > 0.0 && surface_depth < 1.0) {
        vec3 distant_position =
            projectPoint(vxViewProjInv, vec3(projected_point.xy - currentJitter(), surface_depth) * 2.0 - 1.0);
        return dot(ray_position - distant_position, ray_position) > 0.0;
    }
#endif
    return false;
}

// Upscalers expect the near camera's depth convention, including when
// the visible surface was reconstructed from the distant projection.
float device_depth(ivec2 pixel, vec3 camera_relative_position, bool sky) {
    if (sky) return 1.0;
    float depth = texelFetch(depthtex0, pixel, 0).r;
#ifdef VOXY
    if (depth >= 1.0) {
        vec4 clip = gbufferProjection * gbufferModelView * vec4(camera_relative_position, 1.0);
        return clamp(0.5 + 0.5 * clip.z / max(1e-5, clip.w), 0.0, 1.0);
    }
#endif
    return depth;
}
#endif
