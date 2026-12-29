#include "/lib/core/gbuffer.glsl"
#include "/lib/temporal/surface_tag.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/resolve.glsl"
#endif

in vec2 uv;
// Scene inputs:
//   colortex0: camera radiance (rgb) + roughness (a)
//   colortex1: detailed normal & lightmap
//   colortex2: sharp reflection & wet film factor
//   colortex3: flat face normal & material_id
//   colortex4: transparent surface color (window pixels contain the lit print)
//   colortex6: deferred lit opaque radiance (rgb) + signed range (a)
//   colortex8: forward-rendered overlays (particles, glint, beams, outlines)
//   colortex18/21, 1/2 at window pixels: lib/water/window_path.glsl
uniform sampler2D colortex0, colortex1, colortex2, colortex4, colortex6, colortex8, colortex18, colortex21;

#include "/lib/water/window_path.glsl"

#include "/lib/water/optics.glsl"
#include "/program/post/mist.glsl"

// Output to colortex7:
//   rgb = composed linear HDR radiance (water, glass, glossy reflections, volumetric fog, clouds, overlays)
//   a   = visible layer for motion and temporal reuse (lib/temporal/surface_tag.glsl)
/* RENDERTARGETS: 7 */
layout(location = 0) out vec4 composed_hdr_out;

// A pane sees the cloud layer through its own foreground fog. Remove that
// segment here because cameraMedium integrates it after the pane is shaded.
vec3 background_behind_glass(vec3 background, float pane_distance, vec4 cloud_layer) {
    vec4 foreground_fog = fogAt(uv, pane_distance);
    vec3 cloud_radiance =
        max(vec3(0.0), cloud_layer.rgb - foreground_fog.rgb * cloud_layer.a) / max(0.001, foreground_fog.a);
    return cloud_radiance + (1.0 - cloud_layer.a) * background;
}

WindowPath read_window(ivec2 pixel, vec4 decoration) {
    vec4 mirror = texelFetch(colortex2, pixel, 0);
    vec4 transmission = texelFetch(colortex18, pixel, 0);
    vec4 endpoint = texelFetch(colortex21, pixel, 0);
    int target = int(round(mirror.a * 255.0));
    vec3 direction = vec3(0.0), normal = vec3(0.0);
    if (reaches_water(target)) {
        vec4 directions = texelFetch(colortex1, pixel, 0);
        direction = octDecode(directions.xy);
        if (target == window_water) normal = octDecode(directions.zw);
    }
    return WindowPath(transmission.rgb, mirror.rgb * mirror.rgb, decode_window_print(decoration.rgb),
                      transmission.a, endpoint.a, decoration.a > 0.5, target, endpoint.rgb, direction, normal);
}

WaterEntry water_behind_window(WindowPath path) {
    ivec3 cell = ivec3(floor(camera_to_grid(path.endpoint) + 0.0005 * path.direction));
    uvec2 voxel = load_voxel(cell);
    return WaterEntry(path.endpoint, path.direction, path.boundary,
                      voxel_sky_access(voxel), voxel_water_extinction(voxel.x));
}

float cloud_motion_tag(float surface_tag, float surface_distance, vec3 background, vec4 layer,
                       float distance_to_cloud) {
    bool covers_sky = surface_tag == SKY_TAG && layer.a > 0.01;
    bool hides_terrain = surface_tag == OPAQUE_TAG && layer.a > 0.85 && distance_to_cloud * 1.3 < surface_distance;
    if (distance_to_cloud <= 0.0 || (!covers_sky && !hides_terrain)) return surface_tag;

    float cloud_luminance = luminance(layer.rgb);
    float visible_share = cloud_luminance / max(0.00001, cloud_luminance + luminance(background) * (1.0 - layer.a));
    float tag = cloud_tag(distance_to_cloud, visible_share * layer.a);
    return SKY_TAG - tag > 0.0005 ? tag : surface_tag;
}

void main() {
    ivec2 pixel_xy = ivec2(gl_FragCoord.xy);
    // The window pass cannot produce endpoints before Iris has a camera.
    if (!camera_ready()) {
        composed_hdr_out = vec4(0.0, 0.0, 0.0, SKY_TAG);
        return;
    }
    vec4 lit_opaque = textureLod(colortex6, sceneUV(uv), 0.0);
    vec4 camera_light = texelFetch(colortex0, pixel_xy, 0);
    vec3 hdr_color = camera_light.rgb;

    vec3 ray_dir = worldRay(uv);
    SceneHit front = front_hit(uv);
    InterfaceLayer transparent_layer = visible_interface(pixel_xy, front.near_depth);
    vec4 face_meta = texelFetch(colortex3, pixel_xy, 0);

    float dist_to_front = front.found ? length(front.position) : 0.0;
    float motion_tag = front.found ? OPAQUE_TAG : SKY_TAG;

    if (KV_DEBUG != 0) {
        composed_hdr_out = vec4(clamp(hdr_color, vec3(0.0), vec3(4096.0)), motion_tag);
        return;
    }

    int material_id = unpack_surface_id(face_meta);
    bool opaque_hand = front.found && material_id == MAT_HAND;
    if (front.found && material_id == MAT_ENTITY) motion_tag = ACTOR_TAG;
    if (opaque_hand) motion_tag = HAND_TAG;

    // A transparent item still shows the world and clouds behind it.
    // Its motion belongs to the hand, even over an opaque hand pixel.
    bool has_transparent = front.found && transparent_layer.material != MAT_NONE
                           && (!opaque_hand || transparent_layer.material == MAT_HAND);
    bool is_water = has_transparent && is_water_material(transparent_layer.material);
    bool covers_clouds = has_transparent && !is_water;
    bool window_glass = has_transparent && is_window_glass(transparent_layer.material);

    // Glass sees the clouds behind it. Water ends the cloud ray at its
    // surface. Resolve the layer once, then composite on the correct side.
    bool render_layer = render_clouds && isEyeInWater == 0 && !opaque_hand;
    bool glossy_candidate = front.found && !has_transparent && !opaque_hand
                            && camera_light.a < mirror_roughness_limit;
    SceneHit opaque = front;
    if (is_water || window_glass || render_layer || glossy_candidate) opaque = opaque_hit(uv);
    vec4 cloud_layer = vec4(0.0);
    float distance_to_cloud = 0.0;
#ifdef KV_OVERWORLD
    if (render_layer) {
        float limit = is_water ? cloud_limit(front) : cloud_limit(opaque);
        cloud_layer = resolveCloud(uv, limit, distance_to_cloud);
    }
#endif

    float surface_sky_light = 1.0;
    Reflection reflection = Reflection(vec3(0.0), vec3(0.0), vec3(0.0));
    if (has_transparent) {
        surface_sky_light = transparent_layer.sky;
        vec4 layer_color = texelFetch(colortex4, pixel_xy, 0);
        vec3 normal = octDecode(transparent_layer.normal);
        WindowPath window = unobstructed_window(hdr_color, dist_to_front);
        if (window_glass) {
            window = read_window(pixel_xy, layer_color);
            reflection = Reflection(front.position + normal * 0.015, reflect(ray_dir, normal), window.reflection);
            if (window.target == window_surface) hdr_color = window.endpoint;
            else if (window.target == window_sky && dot(ray_dir, window.endpoint) < 0.999999) {
                // A side reflection changed the sky direction. The primary
                // cloud sample belongs to the original line of sight.
                hdr_color = reflectedSky(window.endpoint, 0.0);
                cloud_layer = vec4(0.0);
            }
        } else if (!is_water) {
            if (render_layer) hdr_color = background_behind_glass(hdr_color, dist_to_front, cloud_layer);
            hdr_color = tinted_overlay(hdr_color, front.position, ray_dir, normal, transparent_layer,
                                       layer_color, reflection);
            motion_tag = transparent_layer.material == MAT_HAND ? TRANSLUCENT_HAND_TAG : GLASS_TAG;
        }

        // Free water and glass looking into water share the entire wave,
        // refraction and bed shading path, including its world fallback.
        bool enters_water = is_water || reaches_water(window.target);
        if (enters_water) {
            WaterEntry water = is_water
                ? WaterEntry(front.position, ray_dir, normal, surface_sky_light,
                             water_extinction(transparent_layer.material, layer_color.rgb))
                : water_behind_window(window);
            vec3 to_bed = opaque.position - water.position;
            bool behind = opaque.found && dot(to_bed, water.direction) > 0.0 && dot(to_bed, water.normal) <= 0.0;
            OpticalPath background = OpticalPath(lit_opaque.rgb, behind ? length(to_bed) : 0.0);
            OpticalPath liquid = shade_water(background, water, motion_tag);
            hdr_color = liquid.radiance;
            if (window_glass && !window.on_print && window.apparent_distance > 0.0)
                window.apparent_distance += liquid.travel * WATER_ETA;
        }
        if (window_glass) {
            if (isEyeInWater == 0) {
                bool sky = window.target == window_sky;
                float end = sky ? fogRange(float(fogSteps)) : dist_to_front + window.air_distance;
                hdr_color = window_medium(hdr_color, ray_dir, dist_to_front, end, sky, surface_sky_light);
                if (render_layer && !enters_water)
                    hdr_color = background_behind_glass(hdr_color, dist_to_front, cloud_layer);
            }
            hdr_color = window.transmission * hdr_color + window.print_light;
            motion_tag = glass_tag(dist_to_front, window.apparent_distance);
        }
    } else if (front.found && !opaque_hand) {
        vec4 surface = textureLod(colortex1, sceneUV(uv), 0.0);
        surface_sky_light = surface.w;
        if (glossy_candidate && opaque.found) {
            vec4 response = texelFetch(colortex2, pixel_xy, 0);
            if (peak(response.rgb) > 0.0)
                reflection = glossy_reflection(front.position, ray_dir, face_meta, surface, response);
        }
    }

    if (peak(reflection.weight) > 0.0) {
        OpticalPath reflected = trace_air(reflection.origin, reflection.direction, surface_sky_light, 0.006);
        vec3 mirror_light = reflection.weight * reflected.radiance;
        if (window_glass && luminance(mirror_light) > luminance(hdr_color))
            motion_tag = glass_tag(dist_to_front, dist_to_front + reflected.travel);
        hdr_color += mirror_light;
    }

    // Apply volumetric fog, underwater attenuation, and outdoor aerial perspective.
    if (!opaque_hand) {
        float fog_reach = front.found ? dist_to_front : fogRange(float(fogSteps));
        hdr_color = cameraMedium(hdr_color, ray_dir, fog_reach, front.found, surface_sky_light);
    }

    if (render_layer && !covers_clouds) {
        motion_tag = cloud_motion_tag(motion_tag, dist_to_front, hdr_color, cloud_layer, distance_to_cloud);
        hdr_color = cloud_layer.rgb + (1.0 - cloud_layer.a) * hdr_color;
    }

    // Blend forward-rendered particles, enchantment glint, beacon beams, and selection lines on top.
    vec4 forward_overlay = textureLod(colortex8, sceneUV(uv), 0.0);
    hdr_color = hdr_color * (1.0 - saturate(forward_overlay.a)) + forward_overlay.rgb;

    composed_hdr_out = vec4(clamp(hdr_color, vec3(0.0), vec3(4096.0)), motion_tag);
}
