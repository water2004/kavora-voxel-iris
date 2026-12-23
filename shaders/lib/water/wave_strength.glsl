#ifndef WAVES_GLSL
#define WAVES_GLSL
uniform sampler2D swellTex, chopTex;
float waveStrength(vec2 world_xz) {
    float gust = 0.76 + 0.16 * sin(dot(world_xz, vec2(0.072, 0.053)) - 0.45 * frameTimeCounter)
                 + 0.08 * cos(dot(world_xz, vec2(-0.13, 0.22)) - 0.68 * frameTimeCounter);
    return (0.69 + 1.05 * rainStrength) * gust;
}
#endif
