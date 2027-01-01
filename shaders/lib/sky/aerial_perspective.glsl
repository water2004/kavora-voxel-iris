#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"
vec3 diffuse_air_light() {
    return sky_probe(all_sky_diffuse) * KV_SKY;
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
    float midpoint_altitude = ray_altitude_km(altitude_km, zenith_cosine, 0.5 * segment_length);
    if (segment_length <= 0.512) return air_density_profile(midpoint_altitude);
    float end_altitude = ray_altitude_km(altitude_km, zenith_cosine, segment_length);
    float height_span = abs(end_altitude - altitude_km);
    float curvature_drop = 0.5 * (altitude_km + end_altitude) - midpoint_altitude;
    if (height_span < 0.01) return air_density_profile(max(0.0, midpoint_altitude + curvature_drop / 3.0));
    vec2 inverse_scale_heights = vec2(0.125, 1.0 / 1.2);
    vec2 scaled_height_change = height_span * inverse_scale_heights;
    vec2 correction = 4.0 * curvature_drop * inversesqrt(36.0 + scaled_height_change * scaled_height_change);
    vec2 density = exp(min(vec2(1.0), (correction - min(altitude_km, end_altitude)) * inverse_scale_heights))
                   * (1.0 - exp(-scaled_height_change)) / scaled_height_change;
    return vec3(min(density, vec2(1.0)), abs(ozone_column(altitude_km) - ozone_column(end_altitude)) / height_span);
}

// One segment with a constant incident field at the observer. Does not
// include local mist, in-scattering from blocks or a camera-path fog pass.
vec3 apply_aerial_perspective(vec3 scene_radiance, vec3 ray, float meters, vec3 beam_visibility) {
    float segment_length = max(0.0, meters) * 0.001;
    vec3 density = air_path_density(eye_altitude_km(), ray.y, segment_length) * KV_AERIAL;
    vec3 optical_depth = air_extinction(density, rainStrength) * segment_length;
    vec3 transmittance = exp(-optical_depth);
    float light_cosine = dot(ray, world_sun_direction());
    vec3 sunlight = sky_probe(sun_at_eye);
    vec3 moonlight = sky_probe(moon_at_eye);
    // Visibility belongs to the forward lobe, even just after the host
    // hands the shadow map to the opposite light.
    if (light_cosine >= 0.0) sunlight *= beam_visibility;
    else moonlight *= beam_visibility;
    vec3 source = air_scattering_source(density, air_phase(light_cosine, rainStrength), rainStrength) * sunlight
                  + air_scattering_source(density, air_phase(-light_cosine, rainStrength), rainStrength) * moonlight
                  + air_scattering(density, rainStrength) * sky_probe(air_multiple_scattering);
    return scene_radiance * transmittance + source * scattering_step_weight(optical_depth, transmittance, segment_length);
}

// The atmosphere between the viewer and the cloud layers is outside
// the range of the local terrain shadow.
vec3 apply_aerial_perspective(vec3 scene_radiance, vec3 ray, float meters) {
    return apply_aerial_perspective(scene_radiance, ray, meters, vec3(1.0));
}

#include "/lib/volume/haze.glsl"
