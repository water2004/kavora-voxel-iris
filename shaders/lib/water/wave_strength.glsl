#ifndef WAVES_GLSL
#define WAVES_GLSL
uniform sampler2D swellTex, chopTex;
float waveStrength(vec2 world_xz) {
    vec2 phase = wind_phase(vec2(0.45, 0.68));
    float gust = 0.76 + 0.16 * sin(dot(world_xz, vec2(0.072, 0.053)) - phase.x)
                 + 0.08 * cos(dot(world_xz, vec2(-0.13, 0.22)) - phase.y);
    return (0.69 + 1.05 * rainStrength) * gust;
}
#endif
