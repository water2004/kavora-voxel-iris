#include "/lib/surface/vegetation.glsl"
#include "/lib/temporal/surface_tag.glsl"
#include "/lib/core/frame_history.glsl"
#include "/lib/water/water_motion.glsl"

// World axes, each frame relative to its own camera. Clear sky has
// direction only. A cloud instead has a finite position along that ray.
struct Reprojection {
    vec3 position;
    vec3 previous_position;
    vec2 history_uv;           // previous resolved image, without jitter
    vec2 pixels;               // current to previous in internal render pixels
    float optical_confidence;  // agreement of the two water paths
    float parallax_depth;      // distance along the view ray in blocks
    bool foliage;              // wind motion encoded in the relief bytes
    bool in_front;             // valid prior view and positive clip W, UV may still be off-screen
    bool sky;
    bool actor;                // includes first-person hands
    bool hand;
    bool liquid;
};

Reprojection reproject_pixel(ivec2 pixel_xy, vec2 screen_uv, float surface_tag, SceneHit front) {
    vec3 current_position = front.position;
    bool is_sky = !front.found || is_sky_tag(surface_tag);
    // Transparent hand draws write colortex5. The opaque metadata at
    // the same pixel belongs to the world behind the held item.
    bool is_hand = surface_tag == HAND_TAG || surface_tag == TRANSLUCENT_HAND_TAG;
    bool is_actor = is_hand || surface_tag == ACTOR_TAG || surface_tag >= GLASS_ACTOR_TAG;
    bool is_liquid = is_water_tag(surface_tag);
    if (!has_view_history())
        return Reprojection(current_position, current_position, screen_uv, vec2(0.0),
                            0.0, 0.0, false, false, is_sky, is_actor, is_hand, is_liquid);

    vec3 view_ray = worldRay(screen_uv);
    vec4 face_meta = texelFetch(colortex3, pixel_xy, 0);
    // Only visible terrain owns colortex3. Behind glass or water these
    // bytes describe a different layer. Foliage never stores relief depth,
    // even when its wind animation is disabled.
    bool visible_terrain = front.found && surface_tag == OPAQUE_TAG;
    bool foliage_material = visible_terrain && is_foliage(unpack_surface_id(face_meta));
    bool tracks_wind = foliage_material && front.near_depth < 1.0 && KV_WAVING > 0.0;
    float parallax_depth = visible_terrain && !foliage_material ? unpack_parallax_depth(face_meta) : 0.0;
    if (parallax_depth > 0.0) current_position += view_ray * parallax_depth;

    // camera_displacement is current eye minus previous eye. Adding it
    // moves a stationary point into the previous camera's coordinate frame.
    vec3 previous_position = is_sky ? view_ray : current_position + camera_displacement();
    if (tracks_wind) previous_position.xz += wind_displacement(face_meta);
    bool direction_only = is_sky;
#ifdef KV_OVERWORLD
    // Undo wind advection at the cloud's altitude before projecting it.
    if (is_sky && surface_tag < SKY_TAG) {
        vec3 cloud_relative = view_ray * cloud_distance(surface_tag);
        previous_position = cloud_relative + camera_displacement();
        previous_position.xz -= cloud_displacement(cameraPosition.y + cloud_relative.y);
        direction_only = false;
    }
#endif

    // On horizontal water track the reflection or refraction seen through
    // this pixel. Vertical faces follow ordinary world motion.
    float optical_confidence = 1.0;
    if (is_liquid && abs(octDecode(visible_interface(pixel_xy, front.near_depth).normal).y) > 0.9) {
        previous_position.xz += opticalOffset(current_position, surface_tag, optical_confidence);
    }

    // Project the virtual image. Its previous screen ray crosses
    // the physical window at a different point. Reject history using
    // that intersection, not the depth of the original front pixel.
    vec3 motion_position = previous_position;
    if (surface_tag >= GLASS_TAG) {
        vec3 displacement = camera_displacement();
        motion_position -= glass_displacement(surface_tag) * displacement;
        vec3 normal = octDecode(visible_interface(pixel_xy, front.near_depth).normal);
        float denominator = dot(motion_position, normal);
        if (abs(denominator) > 1e-5) {
            float crossing = dot(previous_position, normal) / denominator;
            if (crossing > 0.0) previous_position = motion_position * crossing;
        }
    }
    vec4 previous_clip =
        gbufferPreviousProjection * gbufferPreviousModelView * vec4(motion_position, direction_only ? 0.0 : 1.0);
    // The raster sample at screen_uv belongs to the ray at screen_uv - jitter.
    // The resolved history lives on pixel centres. Transport the displacement
    // between two unjittered projections to that grid. Otherwise even a still
    // camera resamples history at a different subpixel offset every frame.
    vec2 previous_uv = previous_clip.xy / max(0.0001, previous_clip.w) * 0.5 + 0.5;
    vec2 history_uv = previous_uv + current_jitter_uv();

    // Keep hand motion screen-relative for both TAA and the upscaler.
    // The hand still needs a valid previous view to reuse history.
    if (is_hand) {
        history_uv = screen_uv;
        previous_position = current_position;
    }
    vec2 motion_pixels = (history_uv - screen_uv) * renderSize();
    return Reprojection(current_position, previous_position, history_uv, motion_pixels, optical_confidence,
                        parallax_depth, tracks_wind, previous_clip.w > 0.0, is_sky, is_actor, is_hand, is_liquid);
}
