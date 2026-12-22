#include "/lib/water/water_motion.glsl"

// Temporal reprojection result mapping a current screen pixel back to where the same
// world point (or cloud/water surface) appeared in the previous frame's unjittered buffer.
struct Reprojection {
    vec3 position;
    vec3 previous;
    vec2 historyUV;
    vec2 pixels;
    float optical;
    float pom;
    bool inFront;
    bool sky;
    bool actor;
    bool tracked;
    bool liquid;
};

Reprojection reprojectPixel(ivec2 pixel_coord, vec2 screen_uv, float surface_tag) {
    vec3 current_pos;
    bool is_sky = !surfaceAt(screen_uv, true, current_pos) || surface_tag < 0.0;
    bool is_actor = surface_tag == 0.5;
    bool is_liquid = surface_tag > 1.5 && surface_tag < 4.0;

    vec3 ray_dir = worldRay(screen_uv);
    vec4 face_meta = texelFetch(colortex3, pixel_coord, 0);
    float parallax_depth = !is_sky && !is_actor && !is_liquid && surface_tag != 4.0
        ? unpackPomDist(face_meta)
        : 0.0;
    if (parallax_depth > 0.0) current_pos += ray_dir * parallax_depth;

    // Position relative to the previous frame's camera.
    vec3 prev_pos = is_sky ? ray_dir : current_pos + (cameraPosition - previousCameraPosition);
    bool is_directional = is_sky;
#ifdef KV_OVERWORLD
    // Cloud pixels encode inverse distance in negative surface_tag (< -1.0);
    // unwind cloud wind drift so clouds reproject cleanly without smearing.
    if (is_sky && surface_tag < -1.0) {
        vec3 cloud_relative = ray_dir * (4096.0 / (-1.0 - surface_tag));
        prev_pos = cloud_relative + cameraPosition - previousCameraPosition;
        prev_pos.xz -= cloudAdvection(cameraPosition.y + cloud_relative.y) * simulationDelta;
        is_directional = false;
    }
#endif

    // Account for refracted/reflected optical motion on flat water surfaces.
    float optical_trust = 1.0;
    if (is_liquid && abs(octDecode(interfaceAt(screen_uv).normal).y) > 0.9) {
        prev_pos.xz += opticalOffset(current_pos, surface_tag - 2.0, optical_trust);
    }

    vec4 prev_clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(prev_pos, is_directional ? 0.0 : 1.0);
    vec2 history_uv = prev_clip.xy / max(0.0001, prev_clip.w) * 0.5 + 0.5;

    // First-person hand stays glued to the camera rather than moving with the world.
    bool is_hand = is_actor && unpackSurfaceId(face_meta) == MAT_HAND;
    if (is_hand) {
        history_uv = screen_uv;
        prev_pos = current_pos;
    }
    return Reprojection(
        current_pos, prev_pos, history_uv, (history_uv - screen_uv) * renderSize(),
        optical_trust, parallax_depth, prev_clip.w > 0.0, is_sky, is_actor, is_hand, is_liquid
    );
}
