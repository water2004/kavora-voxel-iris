#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"
vec3 airDiffuse() {
    return airLight(6) * KV_SKY;
}

vec3 directLight() {
    return airLight(dot(sunDir(), keyDir()) > 0.0 ? 0 : 1) / AIR_PI;
}

float ozone_column(float altitude_km) {
    float ozone_offset = clamp(altitude_km - 25.0, -15.0, 15.0);
    return 7.5 + ozone_offset * (1.0 - abs(ozone_offset) / 30.0);
}

// Use the local midpoint in the active world. For distant terrain integrate
// exp(-h/H) along a linear height ramp analytically. Curvature lowers that
// ramp by a parabola, with mean sag 2/3 of its midpoint value for flat rays.
// Weight the correction towards the dense endpoint on steep trajectories.
vec3 air_path_density(float altitude_km, float zenith_cosine, float segment_length) {
    float midpoint_altitude = altitude(altitude_km, zenith_cosine, 0.5 * segment_length);
    if (segment_length <= 0.512) return profiles(midpoint_altitude);
    float end_altitude = altitude(altitude_km, zenith_cosine, segment_length);
    float height_span = abs(end_altitude - altitude_km);
    float curvature_drop = 0.5 * (altitude_km + end_altitude) - midpoint_altitude;
    if (height_span < 0.01) return profiles(max(0.0, midpoint_altitude + curvature_drop / 3.0));
    vec2 inverse_scale_heights = vec2(0.125, 1.0 / 1.2);
    vec2 scaled_height_change = height_span * inverse_scale_heights;
    vec2 correction = 4.0 * curvature_drop * inversesqrt(36.0 + scaled_height_change * scaled_height_change);
    vec2 density = exp(min(vec2(1.0), (correction - min(altitude_km, end_altitude)) * inverse_scale_heights))
                   * (1.0 - exp(-scaled_height_change)) / scaled_height_change;
    return vec3(min(density, vec2(1.0)), abs(ozone_column(altitude_km) - ozone_column(end_altitude)) / height_span);
}

// One segment with a constant incident field at the observer. Does not
// include local mist, in-scattering from blocks or a camera-path fog pass.
vec3 apply_aerial_perspective(vec3 scene_radiance, vec3 ray, float meters) {
    float segment_length = max(0.0, meters) * 0.001;
    vec3 density = air_path_density(airHeight(), ray.y, segment_length) * KV_AERIAL;
    vec3 optical_depth = airExtinction(density, rainStrength) * segment_length;
    vec3 transmittance = exp(-optical_depth);
    float light_cosine = dot(ray, sunDir());
    vec3 source = airSource(density, airPhase(light_cosine, rainStrength), rainStrength) * airLight(0)
                  + airSource(density, airPhase(-light_cosine, rainStrength), rainStrength) * airLight(1)
                  + airScattering(density, rainStrength) * airLight(5);
    return scene_radiance * transmittance + source * stepWeight(optical_depth, transmittance, segment_length);
}

#include "/lib/cloud/haze.glsl"
