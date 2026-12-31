#ifndef WATER_MEDIUM_GLSL
#define WATER_MEDIUM_GLSL

// A bed hit carries the medium at the entry surface. The flat sun path
// outside the voxel window and off-screen refraction use that same medium.
struct WaterColumn {
    float depth; // Vertical separation in blocks, not the slanted light path.
    vec3 extinction;
    float sky_access;
};
const WaterColumn DRY = WaterColumn(0.0, vec3(0.0), 0.0);

// Index of air divided by the index of water. Both cosines are measured
// against the local interface normal on their respective sides.
const float WATER_ETA = 1.0 / 1.333;
float underwater_cosine(float air_cosine) {
    return sqrt(1.0 - WATER_ETA * WATER_ETA * (1.0 - air_cosine * air_cosine));
}

float water_fresnel(float air_cosine, float water_cosine) {
    vec2 incident = vec2(WATER_ETA * air_cosine, air_cosine);
    vec2 transmitted = vec2(water_cosine, WATER_ETA * water_cosine);
    vec2 amplitudes = (incident - transmitted) / (incident + transmitted);
    return 0.5 * dot(amplitudes, amplitudes);
}

// Both directions point back toward the light, tracing from the bed to
// a horizontal surface and then into the sky.
vec3 refracted_sun_direction(vec3 to_light) {
    return vec3(to_light.x * WATER_ETA, underwater_cosine(to_light.y), to_light.z * WATER_ETA);
}

// Power crossing a horizontal interface is E_air cos(theta_air).
// The refracted beam carries this power through a different solid angle.
float water_beam_gain(vec3 to_light, vec3 to_surface) {
    return max(0.0, to_light.y) * (1.0 - water_fresnel(to_light.y, to_surface.y)) / to_surface.y;
}

// Flat-interface limit of the bent beam, also used for distant beds.
vec3 water_beam_transmission(vec3 to_light, vec3 to_surface, float water_distance, vec3 extinction) {
    return exp(-extinction * water_distance) * water_beam_gain(to_light, to_surface);
}

// A single interface can resolve several receivers with different optical
// lengths. They share the incident field and the same refracted direction.
struct WaterMedium {
    vec3 extinction;
    float scattering_path_scale;
    float particle_density;
    vec3 incident_light;
};

WaterMedium sample_water_medium(vec3 ray_direction, vec3 sky_irradiance, vec3 lamp_irradiance,
                                vec3 direct_irradiance, vec3 to_light, vec3 extinction) {
    vec3 to_surface = refracted_sun_direction(to_light);
    float scattering_cosine = clamp(dot(to_surface, ray_direction), -1.0, 1.0);
    float phase = 0.84 * pow(1.16 - 0.8 * scattering_cosine, -1.5);
    float scattering_path_scale = 1.0 + max(-ray_direction.y, 0.0) * 1.24;
    vec3 light = 0.23 * sky_irradiance + 0.33 * KV_LAMPS * lamp_irradiance
                 + KV_SHAFTS * direct_irradiance * (0.25 * phase * water_beam_gain(to_light, to_surface));
    return WaterMedium(extinction, scattering_path_scale, water_particle_density(viewer_climate()), light);
}

vec3 apply_water_medium(vec3 background_radiance, float water_distance, WaterMedium medium) {
    vec3 optical_depth = medium.extinction * water_distance;
    vec3 integral = (1.0 - exp(-optical_depth * medium.scattering_path_scale))
                    / (medium.scattering_path_scale * medium.extinction);
    return background_radiance * exp(-optical_depth)
           + medium.particle_density * integral * medium.incident_light;
}
#endif
