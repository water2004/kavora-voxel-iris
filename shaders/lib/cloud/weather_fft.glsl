#define WEATHER_TRANSFORM
const int FFT_SIZE = 512;
#include "/lib/water/fft.glsl"
layout(rgba16f) uniform image2D weatherMap;

#ifdef WEATHER_SPECTRUM
#include "/lib/core/periodic_lattice.glsl"
#include "/lib/cloud/wind.glsl"

// A circular complex Gaussian yields two independent real fields after
// inversion, without the conjugate pairing a real-only transform needs.
vec2 gaussianMode(ivec2 index, uint salt) {
    vec2 random_pair = randomVector(lattice(ivec3(index, 0), FFT_SIZE, salt)).xy;
    float phi = 6.28318530718 * random_pair.x;
    return sqrt(-2.0 * log(random_pair.y)) * vec2(cos(phi), sin(phi));
}

vec4 spectrum(ivec2 index) {
    const int halfN = FFT_SIZE / 2;
    vec2 wave_vector = vec2(((index + halfN) & (FFT_SIZE - 1)) - halfN);
    if (dot(wave_vector, wave_vector) == 0.0) return vec4(0.0);
    // The broad front can cross the wind. Narrower patches of lift
    // run along it. Each pair uses an independent Gaussian spectrum.
    vec2 front = vec2(dot(wave_vector, vec2(0.8, 0.6)), dot(wave_vector, vec2(-0.6, 0.8)));
    vec2 downwind = normalize(CLOUD_WIND);
    vec2 rolls = vec2(dot(wave_vector, downwind), dot(wave_vector, vec2(-downwind.y, downwind.x)));
    vec2 frequency_radius = vec2(length(front * vec2(1.38, 0.80)), length(rolls * vec2(3.2, 0.72)));
    vec2 log_frequency = log(frequency_radius / vec2(5.8, 28.0)) / vec2(0.74, 0.65);
    // Log-normal energy per octave. Normalize sum(amplitude^2) over k to 1.
    vec2 amplitude = vec2(0.30768048, 0.47451511) * exp(-0.25 * log_frequency * log_frequency) / frequency_radius;
    return vec4(amplitude.x * gaussianMode(index, 158u), amplitude.y * gaussianMode(index, 426u));
}
#endif

void main() {
    int line = int(gl_WorkGroupID.x);
    // The rows and columns are separate dispatches. A complete column
    // fits in shared memory, so reusing the row image cannot overwrite a
    // neighbouring workgroup's input.
    for (int lane_index = indexInLine(); lane_index < FFT_SIZE; lane_index += FFT_LANES) {
#ifdef WEATHER_SPECTRUM
        stages[lane_index] = spectrum(ivec2(lane_index, line));
#else
        stages[lane_index] = imageLoad(weatherMap, ivec2(line, lane_index));
#endif
    }
    int result = inverseFFT();
    for (int lane_index = indexInLine(); lane_index < FFT_SIZE; lane_index += FFT_LANES) {
        vec4 frequency_sample = stages[result + lane_index];
#ifdef WEATHER_SPECTRUM
        imageStore(weatherMap, ivec2(lane_index, line), frequency_sample);
#else
        vec2 state = vec2(0.44, 0.47) + vec2(0.161, 0.191) * frequency_sample.xy;
        imageStore(weatherMap, ivec2(line, lane_index), vec4(state, 0.32 * frequency_sample.zw));
#endif
    }
}
