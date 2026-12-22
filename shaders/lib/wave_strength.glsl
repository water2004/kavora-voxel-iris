#ifndef WAVES_GLSL
#define WAVES_GLSL
uniform sampler2D swellTex, chopTex;
float waveStrength(vec2 x) {
    float gust = .76+.16*sin(dot(x, vec2(.072, .053))-.45*frameTimeCounter)+.08*cos(dot(x, vec2(-.13, .22))-.68*frameTimeCounter);
    return (.69+1.05*rainStrength)*gust;
}
#endif
