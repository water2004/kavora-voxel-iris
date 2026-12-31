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
//   colortex1: normal and lightmap for opaque surfaces
//   colortex2: window endpoint type in alpha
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

// Only radiance attached to a visible surface travels through its
// history. Air light and additive sprites stay in the current frame.
struct ViewLight {
    vec3 radiance;
    vec3 scatter;
    float motion_tag;
};

struct CloudLayer {
    vec4 light;
    float distance_to_eye;
    vec3 air;
};

// Water ends the primary ray. Other transparent layers can reveal
// clouds all the way to the opaque surface behind them.
CloudLayer view_clouds(SceneHit front, bool water, bool hand, float fog_reach, vec4 foreground) {
    CloudLayer cloud = CloudLayer(vec4(0.0), 0.0, foreground.rgb);
#ifdef KV_OVERWORLD
    if (render_clouds && isEyeInWater == 0 && !hand) {
        float limit = water ? cloud_limit(front) : cloud_limit(opaque_hit(uv));
        cloud.light = resolve_cloud_layer(uv, limit, cloud.distance_to_eye);
        if (cloud.light.a > 0.0 && min(fog_reach, cloud.distance_to_eye) < fogRange(float(fogSteps)))
            cloud.air = fogAt(uv, cloud.distance_to_eye).rgb;
    }
#endif
    return cloud;
}

// Cloud radiance already includes the camera's atmospheric attenuation.
// Remove the shared prefix here. It will be applied once to the full pixel.
void clouds_behind_interface(inout ViewLight light, vec4 foreground, CloudLayer cloud) {
    if (cloud.light.a <= 0.0) return;
    float reciprocal = 1.0 / max(0.001, foreground.a);
    light.radiance = (1.0 - cloud.light.a) * light.radiance + cloud.light.rgb * reciprocal;
    vec3 behind = max(vec3(0.0), cloud.air - foreground.rgb) * reciprocal;
    light.scatter = mix(light.scatter, behind, cloud.light.a);
}

void compose_window(inout ViewLight light, vec3 ray, float front_distance, float sky_access,
                    vec4 foreground, CloudLayer cloud) {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    int target = window_target(texelFetch(colortex2, pixel, 0));
    vec4 transmission = texelFetch(colortex18, pixel, 0);
    vec4 endpoint = texelFetch(colortex21, pixel, 0);
    bool sky = target == window_sky;
    bool redirected = sky && dot(ray, endpoint.rgb) < 0.999999;
    if (!sky) light.radiance = endpoint.rgb;
    if (redirected) light.radiance = reflected_sky(endpoint.rgb, 0.0, gl_FragCoord.xy);

    if (isEyeInWater == 0) {
        float end = sky ? fogRange(float(fogSteps)) : front_distance + endpoint.a;
        light.radiance = window_medium(light.radiance, ray, front_distance, end, sky, sky_access,
                                       foreground, light.scatter);
        // A side reflection samples its own sky. A wet endpoint has
        // already integrated its own reflection and underwater path.
        if (!redirected && !reaches_water(target)) clouds_behind_interface(light, foreground, cloud);
        light.scatter *= transmission.rgb;
    }
    vec3 decoration = decode_window_print(texelFetch(colortex4, pixel, 0).rgb);
    light.radiance = transmission.rgb * light.radiance + decoration;
    light.motion_tag = glass_tag(front_distance, transmission.a);
}

void compose_sheet(inout ViewLight light, vec3 position, vec3 ray, InterfaceLayer layer) {
    vec4 sprite = texelFetch(colortex4, ivec2(gl_FragCoord.xy), 0);
    if (is_emissive_sheet(layer)) {
        // Alpha covers the background. Only the animated sprite emits.
        vec3 emission = KV_EMISSION * layer.emission * sprite.rgb * sprite.rgb;
        light.radiance = mix(light.radiance, emission, sprite.a);
        light.scatter *= 1.0 - sprite.a;
        light.motion_tag = EMISSIVE_SHEET_TAG;
        return;
    }
    light.radiance = tinted_overlay(light.radiance, position, ray, decode_octahedral(layer.normal), layer, sprite,
                                    light.scatter);
    light.motion_tag = layer.material == MAT_HAND ? TRANSLUCENT_HAND_TAG : GLASS_TAG;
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

void compose_forward(inout ViewLight light) {
    vec4 overlay = textureLod(colortex8, scene_texture_uv(uv), 0.0);
    if (overlay.a == 0.0) {
        light.scatter += overlay.rgb;
    } else {
        float visible = 1.0 - saturate(overlay.a);
        light.radiance = light.radiance * visible + overlay.rgb;
        light.scatter *= visible;
    }
}

void main() {
    scatter_out = vec4(0.0);
    if (!camera_ready()) {
        composed_hdr_out = vec4(0.0, 0.0, 0.0, SKY_TAG);
        return;
    }
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    SceneHit front = front_hit(uv);
    vec3 camera_light = texelFetch(colortex0, pixel, 0).rgb;
    ViewLight light = ViewLight(camera_light, vec3(0.0), front.found ? OPAQUE_TAG : SKY_TAG);
    if (KV_DEBUG != 0) {
        composed_hdr_out = vec4(clamp(light.radiance, vec3(0.0), vec3(4096.0)), light.motion_tag);
        return;
    }

    int material = unpack_surface_id(texelFetch(colortex3, pixel, 0));
    bool opaque_hand = front.found && material == MAT_HAND;
    if (front.found && material == MAT_ENTITY) light.motion_tag = ACTOR_TAG;
    if (opaque_hand) light.motion_tag = HAND_TAG;

    InterfaceLayer layer = visible_interface(pixel, front.near_depth);
    bool transparent = front.found && layer.material != MAT_NONE && (!opaque_hand || layer.material == MAT_HAND);
    bool water = transparent && is_water_material(layer.material);
    bool window = transparent && is_window_glass(layer.material);
    vec3 ray = world_view_ray(uv);
    float front_distance = front.found ? length(front.position) : 0.0;
    float fog_reach = front.found ? front_distance : fogRange(float(fogSteps));
    vec4 foreground = opaque_hand ? vec4(0.0, 0.0, 0.0, 1.0) : fogAt(uv, fog_reach);
    CloudLayer cloud = view_clouds(front, water, opaque_hand, fog_reach, foreground);

    float sky_access = transparent ? layer.sky : 1.0;
    if (water) {
        vec4 liquid = texelFetch(colortex21, pixel, 0);
        light.radiance = liquid.rgb;
        light.motion_tag = liquid.a;
    } else if (window) {
        compose_window(light, ray, front_distance, sky_access, foreground, cloud);
    } else if (transparent) {
        clouds_behind_interface(light, foreground, cloud);
        compose_sheet(light, front.position, ray, layer);
    } else if (front.found && !opaque_hand) {
        sky_access = surface_sky(texelFetch(colortex1, pixel, 0).w);
    }

    vec4 reflected = texelFetch(colortex22, pixel, 0);
    if (window && luminance(reflected.rgb) > luminance(light.radiance))
        light.motion_tag = glass_tag(front_distance, front_distance + reflected.a);
    light.radiance += reflected.rgb;

    if (!opaque_hand)
        light.radiance = camera_medium(light.radiance, ray, fog_reach, front.found, sky_access, foreground);
    light.scatter = isEyeInWater == 0 ? foreground.rgb + foreground.a * light.scatter : vec3(0.0);

    if ((!transparent || water) && cloud.light.a > 0.0) {
        light.motion_tag = cloud_motion_tag(light.motion_tag, front_distance, light.radiance, cloud.light,
                                            cloud.distance_to_eye);
        light.radiance = cloud.light.rgb + (1.0 - cloud.light.a) * light.radiance;
        light.scatter = mix(light.scatter, cloud.air, cloud.light.a);
    }
    compose_forward(light);
    scatter_out = vec4(clamp(light.scatter, vec3(0.0), vec3(4096.0)), 0.0);
    composed_hdr_out = vec4(clamp(light.radiance, vec3(0.0), vec3(4096.0)), light.motion_tag);
}
