#ifndef KV_FRAME_HISTORY
#define KV_FRAME_HISTORY
#include "/lib/core/bindings.glsl"
#include "/lib/core/view.glsl"

// The upscaler supplies only this frame's jitter. Store the offset used
// for rasterization so the next frame can find unfiltered history texels.
struct RasterViewport {
    vec2 jitter_uv;
    vec2 render_size;
};

// The first 160 bytes of binding 7 carry the two most recent frames.
// Screen-space readers need only this header, independently of probe storage.
layout(std430, binding = KV_BIND_LIGHT_GRID) buffer LightGrid {
    RasterViewport raster_viewports[2];
    vec4 hand_sources[4]; // RGB flux, normalized light level (zero for an unlit hand)
    vec4 hand_offsets[4]; // camera-relative, in blocks
    // Filtered lobes, scrolling draft lobes, direct light, then lamp clusters.
    uvec2 probe_data[];
};

int hand_history_index(int frame_slot, int hand) {
    return 2 * frame_slot + hand;
}

// Beyond this per-frame translation the exposure, cloud and resolved
// colour histories no longer describe the same view. Distances are in blocks.
const float camera_cut_distance = 12.0;

// An invalid camera publishes a zero-sized viewport. Its successor must
// start a new screen history, even when Iris did not reset frameCounter.
bool has_view_history() {
    return frameCounter > 1 && raster_viewports[previous_frame_slot()].render_size == render_extent();
}
#endif
