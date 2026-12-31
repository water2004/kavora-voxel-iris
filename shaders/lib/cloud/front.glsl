#ifndef KV_CLOUD_FRONT
#define KV_CLOUD_FRONT
vec2 forecastOrigin() {
    return vec2(uvec2(cloudSeed, cloudSeed >> 16) & 65535u) * (1.0 / 65536.0);
}

// The FFT stores broad humidity and convection in RG, and two signed
// fields of wind-aligned turbulence in BA. Mix only where needed.
uniform sampler2D cloudWeatherTex;
vec4 sampleWeather(vec2 uv) {
    return periodic2D(cloudWeatherTex, uv);
}
#endif
