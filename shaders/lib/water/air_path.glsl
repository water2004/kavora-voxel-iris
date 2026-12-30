#include "/lib/water/medium.glsl"
#include "/lib/environment/reflection.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/world/screen_trace.glsl"

#include "/lib/temporal/receiver.glsl"
uniform sampler2D colortex23;

// Paths start at the interface in camera-relative world coordinates.
// Travel is in blocks along the outgoing ray, independent of camera range.
struct OpticalPath {
    vec3 radiance;
    float travel;
    vec4 receiver;
};

// A sky miss carries a finite distance for optical reprojection.
const float sky_path_length = 1e4;
const float accepted_screen_confidence = 0.998;

float screen_path(vec3 origin, vec3 direction, bool underwater, sampler2D radiance, out OpticalPath path) {
    ScreenHit hit;
    float confidence =
        trace_screen_ray(origin, direction, underwater ? 40.0 : 96.0, glossy_trace, underwater, hit);
    path.travel = hit.travel;
    path.receiver = confidence > 0.0 ? texelFetch(colortex23, ivec2(hit.uv * renderSize()), 0) : static_receiver;
    path.radiance = confidence > 0.0 ? textureLod(radiance, sceneUV(hit.uv), 0.0).rgb : vec3(0.0);
    return confidence;
}

OpticalPath blend_paths(OpticalPath fallback, OpticalPath screen, float confidence) {
    return OpticalPath(mix(fallback.radiance, screen.radiance, confidence),
                       mix(fallback.travel, screen.travel, confidence),
                       combine_receivers(fallback.receiver, screen.receiver, confidence));
}

// Find the closest point on a short channel as seen along the reflected
// ray. Only the perpendicular distance matters. A finite footprint keeps
// the highlight continuous between unresolved ripples.
float channel_glint(vec3 start, vec3 end, vec3 ray, float travel, float spread) {
    vec3 edge = end - start;
    vec3 across = edge - ray * dot(edge, ray);
    float along = saturate(-dot(start, across) / max(0.0001, dot(across, across)));
    vec3 point = start + along * edge;
    float range = dot(point, ray);
    if (range <= 0.0 || range > travel) return 0.0;
    vec3 miss = point - ray * range;
    float footprint = 0.095 + range * spread;
    float radius2 = dot(miss, miss) / (footprint * footprint);
    return exp2(-1.3 * radius2) / footprint;
}

vec3 reflected_channel(vec3 origin, vec3 ray, float travel, float slope_deviation) {
    vec3 impact = flashEnd.xyz - origin;
    vec3 bend = impact + flashLower.xyz;
    vec3 top = impact + flashUpper.xyz;
    float spread = max(render_pixel_span(1.0), 1.6 * slope_deviation);
    float lower = channel_glint(impact, bend, ray, travel, spread);
    float upper = channel_glint(bend, top, ray, travel, spread);
    return arc_color * (1.7 * flashStart.w * max(lower, upper));
}

OpticalPath trace_air(vec3 origin, vec3 direction, float sky_access, float slope_deviation, vec2 pixel_center) {
    OpticalPath screen;
    float confidence = screen_path(origin, direction, false, colortex6, screen);
    bool lit = flash_active() && flashTiming.y > 0.5;
    if (confidence > 0.0 && lit)
        screen.radiance += reflected_channel(origin, direction, screen.travel, slope_deviation);
    if (confidence > accepted_screen_confidence) return screen;

    OpticalHit hit;
    OpticalPath fallback;
    if (trace_world_ray(origin, direction, 54.0, hit)) {
        fallback = OpticalPath(reflected_hit_radiance(hit, direction), length(hit.point - origin), static_receiver);
    } else {
        vec3 sky = reflectedSky(direction, slope_deviation, pixel_center) * smoothstep(0.0, 0.86, sky_access);
        fallback = OpticalPath(sky, sky_path_length, static_receiver);
    }
    if (lit) fallback.radiance += reflected_channel(origin, direction, fallback.travel, slope_deviation);
    return blend_paths(fallback, screen, confidence);
}
