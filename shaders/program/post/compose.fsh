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
//   colortex2: sharp reflection & puddle coverage
//   colortex3: flat face normal & material_id
//   colortex4: transparent surface color (window pixels contain the lit print)
//   colortex22: weighted reflection radiance and path length
//   colortex8: forward-rendered overlays (particles, glint, beams, outlines)
//   colortex18/21, 2: window transport and resolved water (lib/water/window_path.glsl)
uniform sampler2D colortex0, colortex1, colortex2, colortex3, colortex4, colortex8, colortex18, colortex21, colortex22;

#include "/lib/water/window_path.glsl"

#include "/lib/environment/reflection.glsl"
#include "/lib/water/overlay.glsl"
#include "/program/post/mist.glsl"

// TAA and upscalers receive only radiance that moves with the visible
// layer. The integrated near field takes over the window scratch target.
/* RENDERTARGETS: 7,18 */
layout(location = 0) out vec4 composed_hdr_out;
layout(location = 1) out vec4 scatter_out;

void clouds_behind_interface(inout vec3 radiance, inout vec3 scatter, vec4 prefix, vec4 cloud, vec3 cloud_fog) {
    if (cloud.a <= 0.0) return;
    float reciprocal = 1.0 / max(0.001, prefix.a);
    radiance = (1.0 - cloud.a) * radiance + cloud.rgb * reciprocal;
    scatter = mix(scatter, max(vec3(0.0), cloud_fog - prefix.rgb) * reciprocal, cloud.a);
}

WindowPath read_window(ivec2 pixel, vec4 decoration) {
    vec4 mirror = texelFetch(colortex2, pixel, 0);
    vec4 transmission = texelFetch(colortex18, pixel, 0);
    vec4 endpoint = texelFetch(colortex21, pixel, 0);
    int target = int(round(mirror.a * 255.0));
    return WindowPath(transmission.rgb, mirror.rgb * mirror.rgb, decode_window_print(decoration.rgb),
                      transmission.a, endpoint.a, decoration.a > 0.5, target, endpoint.rgb, vec3(0.0), vec3(0.0));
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
    scatter_out = vec4(0.0);
    // The window pass cannot produce endpoints before Iris has a camera.
    if (!camera_ready()) {
        composed_hdr_out = vec4(0.0, 0.0, 0.0, SKY_TAG);
        return;
    }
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
    vec4 cloud_layer = vec4(0.0);
    float distance_to_cloud = 0.0;
#ifdef KV_OVERWORLD
    if (render_layer) {
        float limit = is_water ? cloud_limit(front) : cloud_limit(opaque_hit(uv));
        cloud_layer = resolveCloud(uv, limit, distance_to_cloud);
    }
#endif

    float far_fog = fogRange(float(fogSteps));
    float fog_reach = front.found ? dist_to_front : far_fog;
    vec4 foreground = opaque_hand ? vec4(0.0, 0.0, 0.0, 1.0) : fogAt(uv, fog_reach);
    vec3 cloud_fog = foreground.rgb;
    if (cloud_layer.a > 0.0 && min(fog_reach, distance_to_cloud) < far_fog)
        cloud_fog = fogAt(uv, distance_to_cloud).rgb;

    vec3 scatter_behind = vec3(0.0);
    float surface_sky_light = 1.0;
    if (is_water) {
        vec4 liquid = texelFetch(colortex21, pixel_xy, 0);
        hdr_color = liquid.rgb;
        motion_tag = liquid.a;
        surface_sky_light = transparent_layer.sky;
    } else if (has_transparent) {
        surface_sky_light = transparent_layer.sky;
        vec4 layer_color = texelFetch(colortex4, pixel_xy, 0);
        vec3 normal = octDecode(transparent_layer.normal);
        if (window_glass) {
            WindowPath window = read_window(pixel_xy, layer_color);
            bool sky = window.target == window_sky;
            if (!sky) {
                hdr_color = window.endpoint;
            } else if (dot(ray_dir, window.endpoint) < 0.999999) {
                // A side reflection changed the sky direction. The primary
                // cloud sample belongs to the original line of sight.
                hdr_color = reflectedSky(window.endpoint, 0.0, gl_FragCoord.xy);
                cloud_layer = vec4(0.0);
            }
            if (isEyeInWater == 0) {
                float end = sky ? far_fog : dist_to_front + window.air_distance;
                hdr_color = window_medium(hdr_color, ray_dir, dist_to_front, end, sky, surface_sky_light,
                                          foreground, scatter_behind);
                if (!reaches_water(window.target))
                    clouds_behind_interface(hdr_color, scatter_behind, foreground, cloud_layer, cloud_fog);
                scatter_behind *= window.transmission;
            }
            hdr_color = window.transmission * hdr_color + window.print_light;
            motion_tag = glass_tag(dist_to_front, window.apparent_distance);
        } else {
            clouds_behind_interface(hdr_color, scatter_behind, foreground, cloud_layer, cloud_fog);
            if (is_emissive_sheet(transparent_layer)) {
                // Alpha controls the view through the animated sprite. Its
                // self-light comes from the texture, not a mirror or the
                // incident energy of all the adjacent emitting cells.
                vec3 emission = KV_EMISSION * transparent_layer.emission * layer_color.rgb * layer_color.rgb;
                hdr_color = mix(hdr_color, emission, layer_color.a);
                scatter_behind *= 1.0 - layer_color.a;
                motion_tag = EMISSIVE_SHEET_TAG;
            } else {
                hdr_color = tinted_overlay(hdr_color, front.position, ray_dir, normal, transparent_layer, layer_color,
                                           scatter_behind);
                motion_tag = transparent_layer.material == MAT_HAND ? TRANSLUCENT_HAND_TAG : GLASS_TAG;
            }
        }
    } else if (front.found && !opaque_hand) {
        surface_sky_light = surface_sky(texelFetch(colortex1, pixel_xy, 0).w);
    }

    vec4 reflected = texelFetch(colortex22, pixel_xy, 0);
    if (window_glass && luminance(reflected.rgb) > luminance(hdr_color))
        motion_tag = glass_tag(dist_to_front, dist_to_front + reflected.a);
    hdr_color += reflected.rgb;

    if (!opaque_hand)
        hdr_color = camera_medium(hdr_color, ray_dir, fog_reach, front.found, surface_sky_light, foreground);
    vec3 scatter = isEyeInWater == 0 ? foreground.rgb + foreground.a * scatter_behind : vec3(0.0);

    if (render_layer && !covers_clouds) {
        motion_tag = cloud_motion_tag(motion_tag, dist_to_front, hdr_color, cloud_layer, distance_to_cloud);
        hdr_color = cloud_layer.rgb + (1.0 - cloud_layer.a) * hdr_color;
        scatter = mix(scatter, cloud_fog, cloud_layer.a);
    }

    // Blend forward-rendered particles, enchantment glint, beacon beams, and selection lines on top.
    vec4 forward_overlay = textureLod(colortex8, sceneUV(uv), 0.0);
    float visible = 1.0 - saturate(forward_overlay.a);
    // Additive light has no surface to reproject. Keep it out of the
    // background's history, alongside the current frame's air light.
    if (forward_overlay.a == 0.0) {
        scatter += forward_overlay.rgb;
    } else {
        hdr_color = hdr_color * visible + forward_overlay.rgb;
        scatter *= visible;
    }
    scatter_out = vec4(clamp(scatter, vec3(0.0), vec3(4096.0)), 0.0);

    composed_hdr_out = vec4(clamp(hdr_color, vec3(0.0), vec3(4096.0)), motion_tag);
}
