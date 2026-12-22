// The 64 lanes process two complex series of 128 (ocean) or 512 (weather) terms.
const int FFT_LANES = int(gl_WorkGroupSize.x*gl_WorkGroupSize.y);
shared vec4 stages[2*FFT_SIZE];
int indexInLine() { return int(gl_LocalInvocationIndex); }
vec2 multiply(vec2 a, vec2 b) {
    return vec2(a.x*b.x-a.y*b.y, a.x*b.y+a.y*b.x);
}
void butterfly(int span, int src, int j) {
    int k = j&(span-1);
    float phase = 3.14159265359*float(k)/float(span);
    vec2 w = vec2(cos(phase), sin(phase));
    vec4 a = stages[src+j];
    vec4 b = stages[src+j+FFT_SIZE/2];
    vec4 v = vec4(multiply(b.xy, w), multiply(b.zw, w));
    int dst = (src^FFT_SIZE)+2*j-k;
    stages[dst] = a+v;
    stages[dst+span] = a-v;
}
void stage(int span, int src) {
    for (int j = indexInLine(); j<FFT_SIZE/2; j += FFT_LANES) butterfly(span, src, j);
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
