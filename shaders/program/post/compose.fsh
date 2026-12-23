#include "/lib/temporal/surface_tag.glsl"
#include "/lib/core/dimensions.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/resolve.glsl"
#endif

in vec2 uv;
// Scene inputs:
//   colortex0: camera-space lit scene (unattenuated, used for reflections/glass)
//   colortex1: detailed normal & lightmap
//   colortex2: sharp reflection & wet film factor
//   colortex3: flat face normal & material_id
//   colortex4: transparent surface color (water/glass)
//   colortex6: deferred lit opaque radiance (rgb) + roughness (a)
//   colortex8: forward-rendered overlays (particles, glint, beams, outlines)
uniform sampler2D colortex0, colortex1, colortex2, colortex3, colortex4, colortex6, colortex8;

#include "/lib/water/optics.glsl"
#include "/program/post/mist.glsl"

// Output to colortex7:
//   rgb = composed linear HDR radiance (water, glass, glossy reflections, volumetric fog, clouds, overlays)
//   a   = surface motion tag for temporal reprojection (1 = solid, 0.5 = entity/hand, 2+ = water, 4 = glass, <= -1 = sky/cloud)
/* RENDERTARGETS: 7 */
layout(location = 0) out vec4 composed_hdr_out;

// A pane sees the cloud layer through its own foreground fog. Remove that
// segment here because cameraMedium integrates it after the pane is shaded.
vec3 background_behind_glass(vec3 background, float pane_distance) {
#ifdef KV_OVERWORLD
    if (render_clouds && isEyeInWater == 0) {
        float pane_cloud_distance;
        vec4 cloud_layer = resolveCloud(uv, pane_cloud_distance);
        vec4 foreground_fog = fogAt(uv, pane_distance);
        vec3 cloud_radiance =
            max(vec3(0.0), cloud_layer.rgb - foreground_fog.rgb * cloud_layer.a) / max(0.001, foreground_fog.a);
        return cloud_radiance + (1.0 - cloud_layer.a) * background;
    }
#endif
    return background;
}

void composite_clouds(inout vec3 hdr_color, inout float motion_tag, bool has_front_surface, float dist_to_front) {
#ifdef KV_OVERWORLD
    // Composite volumetric clouds over sky and distant terrain, encoding inverse cloud distance in motion_tag.
    if (render_clouds && isEyeInWater == 0) {
        float cloud_dist;
        vec4 cloud_layer = resolveCloud(uv, cloud_dist);
        bool cloud_hides_terrain =
            motion_tag == OPAQUE_TAG && cloud_layer.a > 0.85 && cloud_dist * 1.3 < dist_to_front;
        if (cloud_dist > 0.0 && ((!has_front_surface && cloud_layer.a > 0.01) || cloud_hides_terrain)) {
            float cloud_luma = luminance(cloud_layer.rgb);
            float cloud_share =
                cloud_luma / max(0.00001, cloud_luma + luminance(hdr_color) * (1.0 - cloud_layer.a));
            float tag = cloud_tag(cloud_dist, cloud_share * cloud_layer.a);
            if (SKY_TAG - tag > 0.0005) motion_tag = tag;
        }
        hdr_color = cloud_layer.rgb + (1.0 - cloud_layer.a) * hdr_color;
    }
#endif
}

void main() {
    ivec2 pixel_xy = ivec2(gl_FragCoord.xy);
    vec4 lit_opaque = textureLod(colortex6, sceneUV(uv), 0.0);
    vec3 hdr_color = texelFetch(colortex0, pixel_xy, 0).rgb;

    vec3 ray_dir = worldRay(uv);
    vec3 front_pos, back_opaque_pos;
    bool has_front_surface = surfaceAt(uv, true, front_pos);
    bool has_back_opaque = surfaceAt(uv, false, back_opaque_pos);
    InterfaceLayer transparent_layer = interfaceAt(uv);
    vec4 face_meta = texelFetch(colortex3, pixel_xy, 0);

    float dist_to_front = has_front_surface ? length(front_pos) : 0.0;
    float motion_tag = has_front_surface ? OPAQUE_TAG : SKY_TAG;

    if (KV_DEBUG != 0) {
        composed_hdr_out = vec4(clamp(lit_opaque.rgb, vec3(0.0), vec3(4096.0)), motion_tag);
        return;
    }

    int material_id = unpackSurfaceId(face_meta);
    bool is_hand = material_id == MAT_HAND;
    if (has_front_surface && (is_hand || material_id == MAT_ENTITY)) motion_tag = ACTOR_TAG;

    bool has_transparent = has_front_surface && transparent_layer.material != MAT_NONE && !is_hand;
    bool is_water = has_transparent && transparent_layer.material == MAT_WATER;
    bool is_glass_pane = has_transparent && !is_water;

    if (is_glass_pane) hdr_color = background_behind_glass(hdr_color, dist_to_front);

    // Shade water refraction/reflection or glass/ice pane optics; otherwise add glossy reflections on smooth solids.
    if (has_transparent) {
        vec4 transparent_color = texelFetch(colortex4, pixel_xy, 0);
        if (is_water) hdr_color = lit_opaque.rgb;
        vec3 transparent_normal = octDecode(transparent_layer.normal);
        float medium_thickness =
            has_back_opaque && dot(back_opaque_pos - front_pos, ray_dir) > 0.0
                    && (!is_water || dot(back_opaque_pos - front_pos, transparent_normal) < 0.0)
                ? length(back_opaque_pos - front_pos)
                : 0.0;
        float optical_parallax;
        hdr_color = interfaceRadiance(hdr_color, front_pos, ray_dir, transparent_normal, transparent_layer.material,
                                      transparent_layer.sky, transparent_color, medium_thickness, optical_parallax);
        motion_tag = is_water ? WATER_TAG + optical_parallax : GLASS_TAG;
    } else if (has_front_surface && has_back_opaque && lit_opaque.a < 0.56 && !is_hand) {
        hdr_color = gloss(hdr_color, front_pos, ray_dir, face_meta);
    }

    // Apply volumetric fog, underwater attenuation, and outdoor aerial perspective.
    if (!is_hand) {
        float surface_sky_light = has_front_surface ? (has_transparent ? transparent_layer.sky
                                                                       : textureLod(colortex1, sceneUV(uv), 0.0).w)
                                                    : 1.0;
        float fog_reach = has_front_surface ? dist_to_front : fogRange(float(fogSteps));
        hdr_color = cameraMedium(hdr_color, ray_dir, fog_reach, has_front_surface, surface_sky_light);
    }

    if (!is_hand && !is_glass_pane) composite_clouds(hdr_color, motion_tag, has_front_surface, dist_to_front);

    // Blend forward-rendered particles, enchantment glint, beacon beams, and selection lines on top.
    vec4 forward_overlay = textureLod(colortex8, sceneUV(uv), 0.0);
    hdr_color = hdr_color * (1.0 - saturate(forward_overlay.a)) + forward_overlay.rgb;

    composed_hdr_out = vec4(clamp(hdr_color, vec3(0.0), vec3(4096.0)), motion_tag);
}
