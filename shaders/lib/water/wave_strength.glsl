#ifndef WAVES_GLSL
#define WAVES_GLSL
#include "/lib/water/spectrum.glsl"

uniform sampler2D swellTex, chopTex;
const float wave_normal_threshold = 0.92;

bool underwater_wave_face(vec3 normal) {
    return isEyeInWater == 1 && normal.y < -wave_normal_threshold;
}

float wave_strength(vec2 world_xz) {
    vec2 phase = wind_phase(vec2(0.45, 0.68));
    float gust = 0.76 + 0.16 * sin(dot(world_xz, vec2(0.072, 0.053)) - phase.x)
                 + 0.08 * cos(dot(world_xz, vec2(-0.13, 0.22)) - phase.y);
    return (0.69 + 1.05 * rainStrength) * gust;
}

// Water shaded under a roof and its optical motion see the same shelter.
float surface_wind(vec2 world_xz, float sky_access) {
    return wave_strength(world_xz) * mix(0.22, 1.0, sky_access);
}
#endif
