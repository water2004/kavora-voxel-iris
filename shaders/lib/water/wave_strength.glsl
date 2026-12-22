#ifndef WAVES_GLSL
#define WAVES_GLSL
uniform sampler2D swellTex, chopTex;
float waveStrength(vec2 x) {
    float gust = 0.76+0.16*sin(dot(x, vec2(0.072, 0.053))-0.45*frameTimeCounter)+0.08*cos(dot(x, vec2(-0.13, 0.22))-0.68*frameTimeCounter);
    return (0.69+1.05*rainStrength)*gust;
}
#endif
