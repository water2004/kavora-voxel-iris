// Stockham inverse FFT of two complex series. Each of the 64 lanes
// contributes a pair of coefficients to a 128-sample wind spectrum.
shared vec4 stages[2*FFT_SIZE];
int indexInLine() { return int(gl_LocalInvocationIndex); }
vec2 multiply(vec2 a, vec2 b) {
    return vec2(a.x*b.x-a.y*b.y,a.x*b.y+a.y*b.x);
}
void butterfly(int span,int src){
    int j=indexInLine();
    int k=j&(span-1);
    float phase=3.14159265359*float(k)/float(span);
    vec2 w=vec2(cos(phase),sin(phase));
    vec4 a=stages[src+j];
    vec4 b=stages[src+j+FFT_SIZE/2];
    vec4 v=vec4(multiply(b.xy,w),multiply(b.zw,w));
    int dst=(src^FFT_SIZE)+2*j-k;
    stages[dst]=a+v;
    stages[dst+span]=a-v;
}
// Keep all barriers outside control flow for GLSL 4.30.
int inverseFFT() {
    barrier();
    butterfly(1,0);
    barrier();
    butterfly(2,FFT_SIZE);
    barrier();
    butterfly(4,0);
    barrier();
    butterfly(8,FFT_SIZE);
    barrier();
    butterfly(16,0);
    barrier();
    butterfly(32,FFT_SIZE);
    barrier();
    butterfly(64,0);
    barrier();
    return FFT_SIZE;
}
