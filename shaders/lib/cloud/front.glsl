#ifndef KV_CLOUD_FRONT
#define KV_CLOUD_FRONT
vec2 weather_seed_offset() {
    return vec2(uvec2(cloud_seed, cloud_seed >> 16) & 65535u) * (1.0 / 65536.0);
}

// The weather FFT supplies broad humidity and lift, plus two signed
// wind-aligned turbulence fields. Keep its channel layout local to this sampler.
struct WeatherFront {
    float humidity;
    float lift;
    vec2 turbulence;
};

uniform sampler2D cloudWeatherTex;
WeatherFront sample_front(vec2 uv) {
    vec4 values = sample_periodic_xy(cloudWeatherTex, uv);
    return WeatherFront(values.r, values.g, values.ba);
}
#endif
