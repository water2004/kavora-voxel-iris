#ifndef WATER_MEDIUM_GLSL
#define WATER_MEDIUM_GLSL

// A bed hit carries the medium at the entry surface. The flat sun path
// outside the voxel window and off-screen refraction use that same medium.
struct WaterColumn {
    float depth;
    vec3 extinction;
    float sky_access;
};
const WaterColumn DRY = WaterColumn(0.0, vec3(0.0), 0.0);

const float WATER_ETA = 1.0 / 1.333;
float waterFresnel(float incident_cosine) {
    float eta = WATER_ETA;
    float transmitted_cosine = sqrt(1.0 - eta * eta * (1.0 - incident_cosine * incident_cosine));
    vec2 amplitudes =
        (vec2(eta * incident_cosine, incident_cosine) - vec2(transmitted_cosine, eta * transmitted_cosine))
        / (vec2(eta * incident_cosine, incident_cosine) + vec2(transmitted_cosine, eta * transmitted_cosine));
    return 0.5 * dot(amplitudes, amplitudes);
}

vec3 refractedSun(vec3 light) {
    float vertical_component = sqrt(1.0 - WATER_ETA * WATER_ETA * (1.0 - light.y * light.y));
    return vec3(light.x * WATER_ETA, vertical_component, light.z * WATER_ETA);
}

// Power crossing a horizontal interface is E_air cos(theta_air).
// The refracted beam carries this power through a different solid angle.
float waterBeam(vec3 light, vec3 refracted_direction) {
    return max(0.0, light.y) * (1.0 - waterFresnel(light.y)) / refracted_direction.y;
}

// Flat-interface limit of the bent beam, also used for distant beds.
vec3 waterBeamThrough(vec3 light_direction, vec3 refracted_direction, float path, vec3 extinction) {
    return exp(-extinction * path) * waterBeam(light_direction, refracted_direction);
}

// A single interface can resolve several receivers with different optical
// lengths. They share the incident field and the same refracted direction.
struct WaterMedium {
    vec3 extinction;
    float scattering_path_scale;
    float particle_density;
    vec3 incident_light;
};

WaterMedium waterMedium(vec3 ray_direction, vec3 sky_irradiance, vec3 lamp_irradiance, vec3 direct_irradiance,
                        vec3 light_direction, vec3 extinction) {
    vec3 refracted_direction = refractedSun(light_direction);
    float cosine = clamp(dot(refracted_direction, ray_direction), -1.0, 1.0);
    float phase = 0.84 * pow(1.16 - 0.8 * cosine, -1.5);
    float scattering_path_scale = 1.0 + max(-ray_direction.y, 0.0) * 1.24;
    vec3 light = 0.23 * sky_irradiance + 0.33 * KV_LAMPS * lamp_irradiance
                 + KV_SHAFTS * direct_irradiance * (0.25 * phase * waterBeam(light_direction, refracted_direction));
    return WaterMedium(extinction, scattering_path_scale, waterParticles(viewerClimate()), light);
}

vec3 waterPath(vec3 background_radiance, float water_distance, WaterMedium medium) {
    vec3 integral = (1.0 - exp(-medium.extinction * water_distance * medium.scattering_path_scale))
                    / (medium.scattering_path_scale * medium.extinction);
    return background_radiance * exp(-medium.extinction * water_distance)
           + medium.particle_density * integral * medium.incident_light;
}
#endif
