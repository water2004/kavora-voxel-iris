#include "/lib/water/medium.glsl"
#include "/lib/environment/reflection.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/world/screen_trace.glsl"

// Paths start at the interface in camera-relative world coordinates.
// Travel is in blocks along the outgoing ray, independent of camera range.
struct OpticalPath {
    vec3 radiance;
    float travel;
};

// A sky miss carries a finite distance for optical reprojection.
const float sky_path_length = 1e4;
const float accepted_screen_confidence = 0.998;

float screen_path(vec3 origin, vec3 direction, bool underwater, out OpticalPath path) {
    ScreenHit hit;
    float confidence =
        trace_screen_ray(origin, direction, underwater ? 40.0 : 96.0, glossy_trace, underwater, hit);
    path.travel = hit.travel;
    path.radiance = confidence > 0.0 ? textureLod(colortex6, sceneUV(hit.uv), 0.0).rgb : vec3(0.0);
    return confidence;
}

OpticalPath blend_paths(OpticalPath fallback, OpticalPath screen, float confidence) {
    return OpticalPath(mix(fallback.radiance, screen.radiance, confidence),
                       mix(fallback.travel, screen.travel, confidence));
}

OpticalPath trace_air(vec3 origin, vec3 direction, float sky_access, float slope_deviation, vec2 pixel_center) {
    OpticalPath screen;
    float confidence = screen_path(origin, direction, false, screen);
    if (confidence > accepted_screen_confidence) return screen;

    OpticalHit hit;
    OpticalPath fallback;
    if (trace_world_ray(origin, direction, 54.0, hit)) {
        fallback = OpticalPath(hit_radiance(hit, direction, DRY), length(hit.point - origin));
    } else {
        vec3 sky = reflectedSky(direction, slope_deviation, pixel_center) * smoothstep(0.0, 0.86, sky_access);
        fallback = OpticalPath(sky, sky_path_length);
    }
    return blend_paths(fallback, screen, confidence);
}
