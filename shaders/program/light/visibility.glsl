#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/sun_visibility.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex1, colortex3, colortex4;
layout(rgba32f) uniform writeonly image2D colorimg22;

// Water between the surface and the primary light bends the incident ray.
// The camera can be dry, immersed, or looking through an intervening window.
WaterColumn receiver_water(ivec2 pixel, vec2 uv, vec3 position, vec3 face, float sky_light) {
    float depth = front_depth(uv);
    InterfaceLayer layer = visible_interface(pixel, depth);
    bool water_surface = is_water_material(layer.material);
    if (isEyeInWater == 1 && !water_surface)
        return WaterColumn(max(0.05, -position.y), biome_water_extinction(viewer_climate()), sky_light);
    if (isEyeInWater == 0 && is_window_glass(layer.material))
        return water_above(camera_to_grid(position) + face * 0.01);
    if (isEyeInWater == 1 || !water_surface) return DRY;

    SceneHit entry = front_hit(uv, depth);
    if (!entry.found) return DRY;
    vec3 color = layer.material == MAT_COLORED_WATER ? texelFetch(colortex4, pixel, 0).rgb : vec3(1.0);
    return WaterColumn(max(0.0, entry.position.y - position.y), water_extinction(layer.material, color), layer.sky);
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (!camera_ready() || any(greaterThanEqual(pixel, ivec2(render_extent())))) return;
    vec2 uv = (vec2(pixel) + 0.5) * render_pixel_uv();
    SceneHit opaque = opaque_hit(uv);
    if (!opaque.found) return;

    vec4 face_meta = texelFetch(colortex3, pixel, 0);
    vec3 face = decode_octahedral(face_meta.xy);
    SurfaceLighting lighting = unpack_surface_lighting(face_meta);
    float sky_light = surface_sky(texelFetch(colortex1, pixel, 0).w);
    WaterColumn water = DRY;
    if (lighting.material != MAT_HAND) water = receiver_water(pixel, uv, opaque.position, face, sky_light);
    SolarVisibility visibility = trace_sunlight(opaque.position, face, lighting.material, lighting.parallax_visibility,
                                                sky_light, water, KV_SHADOW_TAPS);
    // Submerged pixels have no canopy term. Map their signed delta to [-3, -1].
    float coverage = visibility.submerged ? visibility.caustic_change - 2.0 : visibility.canopy;
    imageStore(colorimg22, pixel, vec4(visibility.transmission, coverage));
}
