// The 512-point weather transform needs two more passes than the wind FFT.
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(512, 1, 1);
const int FFT_SIZE = 512;
#include "/lib/core/inverse_fft.glsl"
layout(rgba16f) uniform image2D weatherMap;

void inverse_weather_line() {
    inverse_fft_through_128();
    fft_stage(128, FFT_SIZE);
    barrier();
    fft_stage(256, 0);
    barrier();
}
