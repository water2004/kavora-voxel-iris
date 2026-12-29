layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(128, 2, 1);
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WIND) writeonly buffer WindTranspose {
    uvec2 coefficients[];
};
uniform float frameTimeCounter;
#include "/program/water/common_wind.glsl"

uint waveSeed(uvec2 wave_cell) {
    uint hash_bits = wave_cell.x * 0x79a84debu + wave_cell.y * 0x41749f01u;
    hash_bits = (hash_bits ^ (hash_bits >> 16)) * 0x7feb352du;
    hash_bits = (hash_bits ^ (hash_bits >> 15)) * 0x846ca68bu;
    return hash_bits ^ (hash_bits >> 16);
}

vec4 coefficient(ivec2 index, int band) {
    if (all(equal(index, ivec2(0))) || any(equal(index, ivec2(64)))) return vec4(0.0);
    ivec2 mode = ((index + 64) & 127) - 64;
    float tile = band == 0 ? 64.0 : 16.0;
    vec2 wave_vector = vec2(mode) * (tauWave / tile);
    float frequency = length(wave_vector);
    float wind = dot(wave_vector, vec2(0.864, 0.5035)) / frequency;
    // A directed log-normal distribution of variance per log(k).
    // Normalize sum(|h|^2) over non-Nyquist modes to 4 cm and 1 cm RMS.
    float peak = tauWave / (band == 0 ? 9.0 : 2.2);
    float log_frequency = log(frequency / peak) / (band == 0 ? 0.56 : 0.55);
    float scale = band == 0 ? 0.00195691 : 0.00197461;
    float amount = scale * exp(-0.25 * log_frequency * log_frequency) * (0.24 + 0.76 * wind * wind) / frequency;
    // Fifteen complete wave cycles per Iris timer period. Quantize the
    // dispersion and evaluate the phase on the same seamless loop.
    const float period = 3600.0 / 15.0;
    float signK = wind < 0.0 ? -1.0 : 1.0;
    uvec2 canonical = uvec2(mode * int(signK) + 64 + band * 128);
    float phase = float(waveSeed(canonical) >> 8) * (tauWave / 16777216.0);
    float speed = signK * round(sqrt(9.81 * frequency) * (period / tauWave)) * (tauWave / period);
    float angle = signK * phase - speed * mod(frameTimeCounter, period);
    vec2 complex_amplitude = amount * vec2(cos(angle), sin(angle));
    return vec4((1.0 + speed) * complex_amplitude,
                multiply(complex_amplitude, vec2(-wave_vector.y, wave_vector.x)));
}

void main() {
    int band = int(gl_WorkGroupID.y);
    int row = int(gl_WorkGroupID.x);
    int lane = indexInLine();
    inverseLine(coefficient(ivec2(lane, row), band), coefficient(ivec2(lane + 64, row), band));
    // Transposed scratch keeps both read stages contiguous.
    coefficients[row + 128 * (lane + 128 * band)] = storeHalf4(transformed(lane));
    coefficients[row + 128 * (lane + 64 + 128 * band)] = storeHalf4(transformed(lane + 64));
}
