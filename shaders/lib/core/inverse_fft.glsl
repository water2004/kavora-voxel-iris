// A workgroup transforms two complex series in parallel, one in XY and
// one in ZW. Both supported lengths (128 and 512) take an odd number of
// stages, so the second half of shared memory always holds the result.
const int FFT_LANES = int(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
shared vec4 fft_samples[2 * FFT_SIZE];
int fft_lane() {
    return int(gl_LocalInvocationIndex);
}

vec2 complex_product(vec2 left, vec2 right) {
    return vec2(left.x * right.x - left.y * right.y, left.x * right.y + left.y * right.x);
}

void fft_butterfly(int span, int source_base, int butterfly_index) {
    int phase_index = butterfly_index & (span - 1);
    float phase = 3.14159265359 * float(phase_index) / float(span);
    vec2 twiddle_factor = vec2(cos(phase), sin(phase));
    vec4 even_pair = fft_samples[source_base + butterfly_index];
    vec4 odd_pair = fft_samples[source_base + butterfly_index + FFT_SIZE / 2];
    vec4 rotated_pair = vec4(complex_product(odd_pair.xy, twiddle_factor), complex_product(odd_pair.zw, twiddle_factor));
    int output_base = (source_base ^ FFT_SIZE) + 2 * butterfly_index - phase_index;
    fft_samples[output_base] = even_pair + rotated_pair;
    fft_samples[output_base + span] = even_pair - rotated_pair;
}

void fft_stage(int span, int source_base) {
    for (int butterfly_index = fft_lane(); butterfly_index < FFT_SIZE / 2; butterfly_index += FFT_LANES)
        fft_butterfly(span, source_base, butterfly_index);
}

// Keep all barriers outside control flow for GLSL 4.30.
void inverse_fft_through_128() {
    barrier();
    fft_stage(1, 0);
    barrier();
    fft_stage(2, FFT_SIZE);
    barrier();
    fft_stage(4, 0);
    barrier();
    fft_stage(8, FFT_SIZE);
    barrier();
    fft_stage(16, 0);
    barrier();
    fft_stage(32, FFT_SIZE);
    barrier();
    fft_stage(64, 0);
    barrier();
}

vec4 fft_result(int sample_index) {
    return fft_samples[FFT_SIZE + sample_index];
}
