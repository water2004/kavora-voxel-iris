#ifndef KV_WEATHER
#define KV_WEATHER
#include "/lib/core/view.glsl"
#include "/lib/cloud/state.glsl"
#include "/lib/cloud/plane.glsl"

// Iris registers cloudShadowTex only when the cloud images exist in shaders.properties.
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
// Precomputed 4-layer cloud shadow map projected along the sun/moon direction.
uniform sampler2D cloudShadowTex;

// Returns the fraction of direct sunlight/moonlight [0, 1] passing through the cloud layers
// at a camera-relative world position pos_relative_to_camera.
float cloud_shadow(vec3 pos_relative_to_camera) {
    vec3 light_dir = key_light_direction();
    float world_y = cameraPosition.y + pos_relative_to_camera.y;
    if (KV_CLOUD_SHADOW == 0.0 || world_y >= CLOUD_BASE + CLOUD_EXTENT || light_dir.y <= 0.04) return 1.0;

    vec2 shadow_uv_offset =
        (pos_relative_to_camera * cloud_shadow_basis(light_dir)) / (cloud_shadow_pitch * vec2(textureSize(cloudShadowTex, 0)));
    float map_edge_fade = 1.0 - smoothstep(0.38, 0.50, length(shadow_uv_offset));
    vec4 layer_transmittance = textureLod(cloudShadowTex, 0.5 + shadow_uv_offset, 0.0);

    float height_above_base = max(0.0, world_y - CLOUD_BASE);
    vec4 slice_heights = cloud_shadow_heights;
    vec4 slice_blend = clamp(
        (height_above_base - slice_heights) / (vec4(slice_heights.yzw, CLOUD_EXTENT) - slice_heights), 0.0, 1.0);
    float visibility = mix(layer_transmittance.r, layer_transmittance.g, slice_blend.x);
    visibility = mix(visibility, layer_transmittance.b, slice_blend.y);
    visibility = mix(visibility, layer_transmittance.a, slice_blend.z);
    visibility = mix(visibility, 1.0, slice_blend.w);

    // A cloud blocks the collimated beam but forwards some light from
    // roughly the same direction. The sky probes already include the overcast veil.
    float daylight = smoothstep(0.0, 0.25, world_sun_direction().y);
    float shadow_strength = mix(0.90, 0.60, daylight) * smoothstep(0.04, 0.085, light_dir.y)
                            * (1.0 - 0.36 * rainStrength);
    return mix(1.0, visibility, shadow_strength * map_edge_fade * KV_CLOUD_SHADOW);
}
#else
float cloud_shadow(vec3 pos_relative_to_camera) {
    return 1.0;
}
#endif
#endif
