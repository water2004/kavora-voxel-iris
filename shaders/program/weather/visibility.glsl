#include "/lib/core/scene_depth.glsl"

// Weather is generated at the unjittered display resolution. Only
// scene attachments use the offset and scale of the current raster.
ivec2 weather_raster_pixel(vec2 display_pixel) {
    vec2 raster = display_pixel * sceneScale() + current_jitter_pixels();
    return clamp(ivec2(raster), ivec2(0), ivec2(renderSize()) - 1);
}

// Do the near test in projected depth. Behind a window, the second
// depth still hides the drop or channel where the wall begins.
// Only the much longer lightning paths can reach distant terrain.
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
    if (front >= 1.0 && channel_range > 0.0) {
        vec2 uv = (vec2(pixel) + 0.5) * pixelSize();
        SceneHit distant = front_hit(uv, front);
        if (distant.found && dot(distant.position, distant.position) < channel_range * channel_range) return 0.0;
    }
#endif
    return transmission;
}
