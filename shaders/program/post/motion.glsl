#include "/lib/surface/vegetation.glsl"
#include "/lib/temporal/surface_tag.glsl"
#include "/lib/light/probe_grid.glsl"
#include "/lib/water/water_motion.glsl"

// Temporal reprojection result mapping a current screen pixel back to where the same
// world point (or cloud/water surface) appeared in the previous frame's unjittered buffer.
struct Reprojection {
    vec3 position;
    vec3 previous_position;
    vec2 history_uv;
    vec2 pixels;
    float optical_confidence;
    float parallax_depth;
    bool foliage;
    bool in_front;
    bool sky;
    bool actor;
    bool hand;
    bool liquid;
};

Reprojection reprojectPixel(ivec2 pixel_xy, vec2 screen_uv, float surface_tag, SceneHit front) {
    vec3 current_position = front.position;
    bool is_sky = !front.found || is_sky_tag(surface_tag);
    // Transparent hand draws write colortex5. The opaque metadata at
    // the same pixel belongs to the world behind the held item.
    bool is_hand = surface_tag == HAND_TAG || surface_tag == TRANSLUCENT_HAND_TAG;
    bool is_actor = is_hand || surface_tag == ACTOR_TAG;
    bool is_liquid = is_water_tag(surface_tag);
    if (!has_view_history())
        return Reprojection(current_position, current_position, screen_uv, vec2(0.0),
                            0.0, 0.0, false, false, is_sky, is_actor, is_hand, is_liquid);

    vec3 view_ray = worldRay(screen_uv);
    vec4 face_meta = texelFetch(colortex3, pixel_xy, 0);
    // Only the visible opaque layer owns these bytes. Glass and water
    // can have an independently swaying surface behind them.
    bool terrain = front.found && surface_tag == OPAQUE_TAG;
    bool plant = terrain && is_foliage(unpack_surface_id(face_meta));
    bool foliage = plant && front.near_depth < 1.0 && KV_WAVING > 0.0;
    float parallax_depth = terrain && !plant ? unpack_parallax_depth(face_meta) : 0.0;
    if (parallax_depth > 0.0) current_position += view_ray * parallax_depth;

    // Position relative to the previous frame's camera.
    vec3 previous_position = is_sky ? view_ray : current_position + camera_displacement();
    if (foliage) previous_position.xz += wind_displacement(face_meta);
    bool is_directional = is_sky;
#ifdef KV_OVERWORLD
    // Cloud pixels encode inverse distance in negative surface_tag (< -1.0);
    // unwind cloud wind drift so clouds reproject cleanly without smearing.
    if (is_sky && surface_tag < SKY_TAG) {
        vec3 cloud_relative = view_ray * cloud_distance(surface_tag);
        previous_position = cloud_relative + camera_displacement();
        previous_position.xz -= cloudAdvection(cameraPosition.y + cloud_relative.y) * simulationDelta;
        is_directional = false;
    }
#endif

    // Account for refracted/reflected optical motion on flat water surfaces.
    float optical_trust = 1.0;
    if (is_liquid && abs(octDecode(visible_interface(pixel_xy, front.near_depth).normal).y) > 0.9) {
        previous_position.xz += opticalOffset(current_position, surface_tag, optical_trust);
    }

    vec4 previous_clip =
        gbufferPreviousProjection * gbufferPreviousModelView * vec4(previous_position, is_directional ? 0.0 : 1.0);
    // The raster sample at screen_uv belongs to the ray at screen_uv - jitter.
    // The resolved history lives on pixel centres. Transport the displacement
    // between two unjittered projections to that grid. Otherwise even a still
    // camera resamples history at a different subpixel offset every frame.
    vec2 previous_uv = previous_clip.xy / max(0.0001, previous_clip.w) * 0.5 + 0.5;
    vec2 history_uv = previous_uv + currentJitter();

    // First-person hand stays glued to the camera rather than moving with the world.
    if (is_hand) {
        history_uv = screen_uv;
        previous_position = current_position;
    }
    return Reprojection(current_position, previous_position, history_uv, (history_uv - screen_uv) * renderSize(),
                        optical_trust, parallax_depth, foliage, previous_clip.w > 0.0, is_sky, is_actor, is_hand, is_liquid);
}
