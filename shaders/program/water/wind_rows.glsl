#include "/lib/core/procedural_seed.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(128, 2, 1);
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WIND) writeonly buffer WindTranspose {
    uvec2 coefficients[];
};
uniform float frameTimeCounter;
#include "/program/water/common_wind.glsl"

uint wave_seed(uvec2 wave_cell) {
    uint hash_bits = wave_cell.x * 0x79a84debu + wave_cell.y * 0x41749f01u;
    return mix_seed(hash_bits);
}

vec4 wave_coefficient(ivec2 index, int band) {
    if (all(equal(index, ivec2(0))) || any(equal(index, ivec2(FFT_SIZE / 2)))) return vec4(0.0);
    ivec2 mode = ((index + FFT_SIZE / 2) & (FFT_SIZE - 1)) - FFT_SIZE / 2;
    WaveBand spectrum = band == 0 ? swell_band : chop_band;
    vec2 wave_vector = vec2(mode) * (wave_tau / spectrum.period);
    float frequency = length(wave_vector);
    float wind = dot(wave_vector, vec2(0.864, 0.5035)) / frequency;
    // A directed log-normal distribution of variance per log(k).
    // Normalize sum(|h|^2) over non-Nyquist modes to 4 cm and 1 cm RMS.
    float peak = wave_tau / spectrum.peak_wavelength;
    float log_frequency = log(frequency / peak) / (band == 0 ? 0.56 : 0.55);
    float scale = band == 0 ? 0.00195691 : 0.00197461;
    float amount = scale * exp(-0.25 * log_frequency * log_frequency) * (0.24 + 0.76 * wind * wind) / frequency;
    // Fifteen complete wave cycles per Iris timer period. Quantize the
    // dispersion and evaluate the phase on the same seamless loop.
    const float period = 3600.0 / 15.0;
    float propagation_sign = wind < 0.0 ? -1.0 : 1.0;
    uvec2 canonical = uvec2(mode * int(propagation_sign) + FFT_SIZE / 2 + band * FFT_SIZE);
    float phase = float(wave_seed(canonical) >> 8) * (wave_tau / 16777216.0);
    float speed = propagation_sign * round(sqrt(9.81 * frequency) * (period / wave_tau)) * (wave_tau / period);
    float angle = propagation_sign * phase - speed * mod(frameTimeCounter, period);
    vec2 complex_amplitude = amount * vec2(cos(angle), sin(angle));
    return vec4((1.0 + speed) * complex_amplitude,
                complex_product(complex_amplitude, vec2(-wave_vector.y, wave_vector.x)));
}

void main() {
    int band = int(gl_WorkGroupID.y);
    int row = int(gl_WorkGroupID.x);
    int lane = fft_lane();
    int opposite = lane + FFT_SIZE / 2;
    inverse_wave_line(wave_coefficient(ivec2(lane, row), band), wave_coefficient(ivec2(opposite, row), band));
    coefficients[wave_coefficient_index(row, lane, band)] = storeHalf4(fft_result(lane));
    coefficients[wave_coefficient_index(row, opposite, band)] = storeHalf4(fft_result(opposite));
}
