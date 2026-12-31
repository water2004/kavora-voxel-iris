// The complex lanes encode height + i*vertical speed and slope.x + i*slope.z.
const float wave_tau = 6.28318530718;
#include "/lib/water/spectrum.glsl"
const int FFT_SIZE = wave_resolution;
#include "/lib/core/inverse_fft.glsl"

void inverse_wave_line(vec4 first, vec4 second) {
    fft_samples[fft_lane()] = first;
    fft_samples[fft_lane() + FFT_SIZE / 2] = second;
    inverse_fft_through_128();
}

// Rows write columns contiguously for the next FFT dispatch.
int wave_coefficient_index(int row, int column, int band) {
    return row + wave_resolution * (column + wave_resolution * band);
}
