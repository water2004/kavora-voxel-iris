#include "/lib/core/scene_depth.glsl"
#include "/lib/cloud/state.glsl"
#include "/lib/surface/vegetation.glsl"
#include "/lib/temporal/surface_tag.glsl"
#include "/lib/temporal/receiver.glsl"
#include "/lib/core/frame_history.glsl"
#include "/lib/water/water_motion.glsl"
uniform sampler2D colortex1, colortex3, colortex23;

// World axes, each frame relative to its own camera. Clear sky has
// direction only. A cloud instead has a finite position along that ray.
struct Reprojection {
    vec3 position;
    vec3 previous_position;    // physical surface crossing used for depth tests
    vec3 face;                 // normal of the surface at position
    vec2 history_uv;           // previous resolved image, without jitter
    float travel_pixels;       // reprojection distance on the internal render grid
    float sway_pixels;         // plant motion relative to its background, excluding camera motion
    float optical_confidence;  // agreement of the two water paths
    float parallax_depth;      // distance along the view ray in blocks
    float light_change;        // changing light at the optical receiver
    bool foliage;
    bool in_front;             // valid prior view and positive clip W, UV may still be off-screen
    bool sky;
    bool actor;                // includes first-person hands
    bool hand;
    bool liquid;
};

// An animated sheet owns its own motion. Glass and water forward motion
// from their displaced optical hit. The opaque pixel belongs to neither.
vec4 visible_receiver(ivec2 pixel, float tag, bool optical, bool sky_or_hand) {
    if (tag == EMISSIVE_SHEET_TAG) return vec4(static_receiver.xyz, 1.0);
    // Painted texels already track their pane. The optical hit can be
    // a moving animal or leaf several metres behind it.
    if (sky_or_hand || is_glass_print(tag)) return static_receiver;
    return optical ? texelFetch(colortex1, pixel, 0) : texelFetch(colortex23, pixel, 0);
}

// Track the virtual image for colour, but test history at the point
// where its ray crossed the actual interface in the previous frame.
vec3 interface_motion(float tag, vec3 position, vec3 normal, vec3 receiver_delta, float sky_access,
                      inout vec3 previous_surface, inout float confidence) {
    bool below = underwater_wave_face(normal);
    if (is_water_tag(tag) && (normal.y > wave_normal_threshold || below)) {
        previous_surface.xz += wave_motion_offset(position, tag, receiver_delta, sky_access, below, confidence);
        return previous_surface;
    }
    vec3 virtual_image = position + receiver_distance_ratio(tag) * (camera_displacement() + receiver_delta);
    float denominator = dot(virtual_image, normal);
    if (abs(denominator) > 1e-5) {
        float crossing = dot(previous_surface, normal) / denominator;
        if (crossing > 0.0) previous_surface = virtual_image * crossing;
    }
    return virtual_image;
}

Reprojection reproject_pixel(ivec2 pixel, vec2 screen_uv, float tag, SceneHit front) {
    bool sky = !front.found || is_sky_tag(tag);
    bool hand = tag == HAND_TAG || tag == TRANSLUCENT_HAND_TAG;
    bool liquid = is_water_tag(tag);
    bool optical = liquid || is_glass_tag(tag);
    vec4 receiver = visible_receiver(pixel, tag, optical, sky || hand);
    bool actor = hand || receiver_is_actor(receiver);
    if (!has_view_history())
        return Reprojection(front.position, front.position, vec3(0.0), screen_uv, 0.0,
                            0.0, 0.0, 0.0, 0.0, false, false, sky, actor, hand, liquid);

    // Edits and motion refer to the same physical face. Behind an
    // interface the opaque G-buffer describes a different surface.
    vec3 face;
    float parallax_depth = 0.0;
    float sky_access = 0.0;
    if (optical || tag == EMISSIVE_SHEET_TAG) {
        InterfaceLayer layer = visible_interface(pixel, front.near_depth);
        face = decode_octahedral(layer.normal);
        sky_access = layer.sky;
    } else {
        vec4 metadata = texelFetch(colortex3, pixel, 0);
        face = decode_octahedral(metadata.xy);
        if (front.found && tag == OPAQUE_TAG) parallax_depth = unpack_parallax_depth(metadata);
    }
    bool foliage = receiver_is_foliage(receiver);
    vec3 receiver_delta = vec3(0.0);
    float sway_pixels = 0.0;
    if (foliage && KV_WAVING > 0.0) {
        receiver_delta.xz = receiver_wind(receiver) * wind_travel(previous_wind_delta());
        // A distant leaf seen through a nearby pane moves at the apparent
        // distance of the leaf. The pane depth alone overstates its sway.
        float pixel_span = render_pixel_span(max(length(front.position), 0.1));
        sway_pixels = receiver_distance_ratio(tag) * length(receiver_delta) / pixel_span;
    }

    vec3 view_ray = world_view_ray(screen_uv);
    vec3 position = front.position;
    if (parallax_depth > 0.0) position += view_ray * parallax_depth;
    vec3 previous_surface = sky ? view_ray : position + camera_displacement();
    bool direction_only = sky;
#ifdef KV_OVERWORLD
    if (sky && tag < SKY_TAG) {
        vec3 cloud = view_ray * cloud_distance(tag);
        previous_surface = cloud + camera_displacement();
        previous_surface.xz -= cloud_displacement(cameraPosition.y + cloud.y);
        direction_only = false;
    }
#endif

    float confidence = 1.0;
    vec3 motion_position;
    if (optical) {
        motion_position = interface_motion(tag, position, face, receiver_delta, sky_access,
                                           previous_surface, confidence);
    } else {
        previous_surface += receiver_delta;
        motion_position = previous_surface;
    }
    vec4 previous_clip =
        gbufferPreviousProjection * gbufferPreviousModelView * vec4(motion_position, direction_only ? 0.0 : 1.0);
    // The raster sample at screen_uv belongs to the ray at screen_uv - jitter.
    // Apply its unjittered displacement to the centre of the resolved pixel.
    vec2 previous_uv = previous_clip.xy / max(0.0001, previous_clip.w) * 0.5 + 0.5;
    vec2 history_uv = previous_uv + current_jitter_uv();
    if (hand) {
        history_uv = screen_uv;
        previous_surface = position;
    }
    float travel_pixels = length((history_uv - screen_uv) * render_extent());
    return Reprojection(position, previous_surface, face, history_uv, travel_pixels, sway_pixels, confidence,
                        parallax_depth, receiver.w, foliage, previous_clip.w > 0.0, sky, actor, hand, liquid);
}
