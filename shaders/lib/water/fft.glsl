// The 64 lanes process two complex series of 128 (ocean) or 512 (weather) terms.
const int FFT_LANES = int(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
shared vec4 stages[2 * FFT_SIZE];
int indexInLine() {
    return int(gl_LocalInvocationIndex);
}

vec2 multiply(vec2 left, vec2 right) {
    return vec2(left.x * right.x - left.y * right.y, left.x * right.y + left.y * right.x);
}

void butterfly(int span, int source_base, int butterfly_index) {
    int phase_index = butterfly_index & (span - 1);
    float phase = 3.14159265359 * float(phase_index) / float(span);
    vec2 twiddle_factor = vec2(cos(phase), sin(phase));
    vec4 even_pair = stages[source_base + butterfly_index];
    vec4 odd_pair = stages[source_base + butterfly_index + FFT_SIZE / 2];
    vec4 rotated_pair = vec4(multiply(odd_pair.xy, twiddle_factor), multiply(odd_pair.zw, twiddle_factor));
    int output_base = (source_base ^ FFT_SIZE) + 2 * butterfly_index - phase_index;
    stages[output_base] = even_pair + rotated_pair;
    stages[output_base + span] = even_pair - rotated_pair;
}

void stage(int span, int source_base) {
    for (int butterfly_index = indexInLine(); butterfly_index < FFT_SIZE / 2; butterfly_index += FFT_LANES)
        butterfly(span, source_base, butterfly_index);
}

// Keep all barriers outside control flow for GLSL 4.30.
int inverseFFT() {
    barrier();
    stage(1, 0);
    barrier();
    stage(2, FFT_SIZE);
    barrier();
    stage(4, 0);
    barrier();
    stage(8, FFT_SIZE);
    barrier();
    stage(16, 0);
    barrier();
    stage(32, FFT_SIZE);
    barrier();
    stage(64, 0);
    barrier();
#ifdef WEATHER_TRANSFORM
    stage(128, FFT_SIZE);
    barrier();
    stage(256, 0);
    barrier();
#endif
    return FFT_SIZE;
}
