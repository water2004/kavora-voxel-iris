#include "/lib/core/scene_depth.glsl"

// Weather is generated at the unjittered display resolution. Only
// scene attachments use the offset and scale of the current raster.
ivec2 weather_raster_pixel(vec2 display_pixel) {
    vec2 raster = display_pixel * viewport_scale() + current_jitter_pixels();
    return clamp(ivec2(raster), ivec2(0), ivec2(render_extent()) - 1);
}

// Do the near test in projected depth. Behind a window, the second
// depth still hides the drop or channel where the wall begins.
// At low view distance Voxy terrain can occlude even the illuminated rain.
float weather_transmission(ivec2 pixel, float depth, float channel_range) {
    float front = texelFetch(depthtex0, pixel, 0).r;
    float transmission = 1.0;
    if (front < 1.0 && front <= depth) {
        int material = visible_interface(pixel, front).material;
        if (!is_window_glass(material)) return 0.0;
        front = texelFetch(depthtex1, pixel, 0).r;
        if (front < 1.0 && front <= depth) return 0.0;
        transmission = material == MAT_CLEAR_GLASS ? 0.83 : 0.32;
    }
#ifdef VOXY
    if (front >= 1.0) {
        vec2 uv = (vec2(pixel) + 0.5) * render_pixel_uv();
        SceneHit distant = scene_hit(uv, front, transmission == 1.0);
        if (distant.found) {
            // Lightning supplies a range even beyond the native far plane.
            float distance_to_weather = channel_range > 0.0 ? channel_range : length(reconstruct_world_offset(uv, depth));
            if (length(distant.position) < distance_to_weather) return 0.0;
        }
    }
#endif
    return transmission;
}
