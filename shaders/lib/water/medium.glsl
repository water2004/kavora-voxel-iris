#ifndef WATER_MEDIUM_GLSL
#define WATER_MEDIUM_GLSL

const float WATER_ETA = 1.0 / 1.333;
float waterFresnel(float incident_cosine) {
    float eta = WATER_ETA;
    float muT = sqrt(1.0 - eta * eta * (1.0 - incident_cosine * incident_cosine));
    vec2 amplitudes = (vec2(eta * incident_cosine, incident_cosine) - vec2(muT, eta * muT))
                      / (vec2(eta * incident_cosine, incident_cosine) + vec2(muT, eta * muT));
    return 0.5 * dot(amplitudes, amplitudes);
}

vec3 refractedSun(vec3 light) {
    float vertical_component = sqrt(1.0 - WATER_ETA * WATER_ETA * (1.0 - light.y * light.y));
    return vec3(light.x * WATER_ETA, vertical_component, light.z * WATER_ETA);
}

// Power crossing a horizontal interface is E_air cos(theta_air).
// The refracted beam carries this power through a different solid angle.
float waterBeam(vec3 light, vec3 below) {
    return max(0.0, light.y) * (1.0 - waterFresnel(light.y)) / below.y;
}

// Flat-interface limit of the bent beam, also used for distant beds.
vec3 waterBeamThrough(vec3 air, vec3 bent, float path, vec3 sigma) {
    return exp(-sigma * path) * waterBeam(air, bent);
}

// A single interface can resolve several receivers with different optical
// lengths. They share the incident field and the same refracted direction.
struct WaterMedium {
    vec3 sigma;
    float ratio;
    float particles;
    vec3 light;
};

WaterMedium waterMedium(vec3 dir, vec3 dome, vec3 local, vec3 sun, vec3 air, vec4 climate) {
    vec3 bent = refractedSun(air);
    float cosine = clamp(dot(bent, dir), -1.0, 1.0);
    float phase = 0.84 * pow(1.16 - 0.8 * cosine, -1.5);
    float ratio = 1.0 + max(-dir.y, 0.0) * 1.24;
    vec3 light = 0.23 * dome + 0.33 * KV_LAMPS * local + KV_SHAFTS * sun * (0.25 * phase * waterBeam(air, bent));
    return WaterMedium(waterAttenuation(climate), ratio, waterParticles(climate), light);
}

vec3 waterPath(vec3 bottom, float reach, WaterMedium medium) {
    vec3 integral = (1.0 - exp(-medium.sigma * reach * medium.ratio)) / (medium.ratio * medium.sigma);
    return bottom * exp(-medium.sigma * reach) + medium.particles * integral * medium.light;
}

vec3 waterPath(vec3 bottom, vec3 dir, float reach, vec3 dome, vec3 local, vec3 sun, vec3 air, vec4 climate) {
    return waterPath(bottom, reach, waterMedium(dir, dome, local, sun, air, climate));
}
#endif
