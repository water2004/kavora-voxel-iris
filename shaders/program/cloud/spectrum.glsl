#include "/lib/cloud/weather_fft.glsl"
#include "/lib/core/periodic_lattice.glsl"
#include "/lib/cloud/wind.glsl"

// A circular complex Gaussian yields two independent real fields after
// inversion, without the conjugate pairing a real-only transform needs.
vec2 gaussian_mode(ivec2 index, uint salt) {
    vec2 random_pair = lattice_random_vector(lattice_seed(ivec3(index, 0), FFT_SIZE, salt)).xy;
    float phi = 6.28318530718 * random_pair.x;
    return sqrt(-2.0 * log(random_pair.y)) * vec2(cos(phi), sin(phi));
}

vec4 weather_spectrum(ivec2 index) {
    const int half_size = FFT_SIZE / 2;
    vec2 wave_vector = vec2(((index + half_size) & (FFT_SIZE - 1)) - half_size);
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
    return vec4(amplitude.x * gaussian_mode(index, 158u), amplitude.y * gaussian_mode(index, 426u));
}

void main() {
    int row = int(gl_WorkGroupID.x);
    for (int column = fft_lane(); column < FFT_SIZE; column += FFT_LANES)
        fft_samples[column] = weather_spectrum(ivec2(column, row));
    inverse_weather_line();
    for (int column = fft_lane(); column < FFT_SIZE; column += FFT_LANES)
        imageStore(weatherMap, ivec2(column, row), fft_result(column));
}
