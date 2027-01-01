#include "/lib/volume/froxel_grid.glsl"

// Integrate exp(-max(height,0)/scale) along a straight segment. Split
// at sea level before integrating so a descending path through a valley
// does not extrapolate an exponential profile underground.
float haze_column(float start, float finish, float distance) {
    float low = min(start, finish) - 64.0, high = max(start, finish) - 64.0;
    float fraction = clamp(-low / max(0.0001, high - low), 0.0, 1.0);
    float scaled_height_span = (max(0.0, high) - max(0.0, low)) / KV_HAZE_HEIGHT;
    float mean = scaled_height_span < 0.01 ? 1.0 - 0.5 * scaled_height_span
                                           : (1.0 - exp(-scaled_height_span)) / scaled_height_span;
    return distance * mix(exp(-max(0.0, low) / KV_HAZE_HEIGHT) * mean, 1.0, fraction);
}

// Only the camera path has a froxel prefix. Integrate the remaining
// low-altitude aerosol once, irrespective of the background it veils.
float haze_transmission(float slope, float start, float end, vec4 climate) {
    float mass = haze_column(cameraPosition.y + start * slope, cameraPosition.y + end * slope, end - start);
    float dawn = smoothstep(-0.13, 0.03, world_sun_direction().y) * (1.0 - smoothstep(0.17, 0.56, world_sun_direction().y));
    return exp(-KV_FOG * mass * (haze_density(climate, rainStrength) + 0.00065 * KV_MORNING_MIST * dawn));
}

vec3 terrain_haze(vec3 scene_radiance, vec3 ray, float meters, vec3 beam_visibility) {
    if (meters <= air_fog_limit || KV_FOG <= 0.0) return scene_radiance;
    vec4 climate = viewer_climate();
    float transmission = haze_transmission(ray.y, air_fog_limit, meters, climate);
    // A horizontal band of pure sky colour makes successive ridges
    // disappear into each other. The lower atmosphere also sees the land.
    vec3 horizon = atmospheric_radiance(ray, world_sun_direction(), rainStrength);
    float land = 1.0 - smoothstep(-0.4, 0.14, ray.y);
    // The sky LUT includes the bright forward lobe. A shadow removes its
    // excess over diffuse sky light, leaving the ambient haze intact.
    vec3 diffuse = diffuse_air_light();
    horizon -= (1.0 - beam_visibility) * max(horizon - diffuse, vec3(0.0));
    vec3 source = mix(horizon, diffuse * 0.78, land * 0.48) * haze_tint(climate);
    return mix(source, scene_radiance, transmission);
}
