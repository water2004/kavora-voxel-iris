// The complex lanes encode height + i*vertical speed and slope.x + i*slope.z.
const float tauWave = 6.28318530718;
#include "/lib/water/spectrum.glsl"
const int FFT_SIZE = wave_resolution;
#include "/lib/water/fft.glsl"

int windResult;
void inverseLine(vec4 first, vec4 second) {
    stages[indexInLine()] = first;
    stages[indexInLine() + FFT_SIZE / 2] = second;
    windResult = inverseFFT();
}

vec4 transformed(int sample_index) {
    return stages[windResult + sample_index];
}
