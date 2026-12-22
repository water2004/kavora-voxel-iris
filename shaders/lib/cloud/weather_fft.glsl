#define WEATHER_TRANSFORM
const int FFT_SIZE = 512;
#include "/lib/water/fft.glsl"
layout(rgba16f) uniform image2D weatherMap;

#ifdef WEATHER_SPECTRUM
#include "/lib/cloud/cloud_lattice.glsl"

// A circular complex Gaussian yields two independent real fields after
// inversion, without the conjugate pairing a real-only transform needs.
vec2 gaussianMode(ivec2 index, uint salt) {
    vec2 xi = randomVector(lattice(ivec3(index, 0), FFT_SIZE, salt)).xy;
    float phi = 6.28318530718*xi.x;
    return sqrt(-2.0*log(xi.y))*vec2(cos(phi), sin(phi));
}

vec4 spectrum(ivec2 index) {
    const int halfN = FFT_SIZE/2;
    vec2 k = vec2(((index+halfN)&(FFT_SIZE-1))-halfN);
    if (dot(k, k) == 0.0) return vec4(0.0);
    // A 32.768 km torus. Broad humid fronts and convection on a 5.6 km
    // scale, torn into smaller patches by two ~1 km wind-aligned fields.
    vec2 along = vec2(dot(k, vec2(0.8, 0.6)), dot(k, vec2(-0.6, 0.8)));
    vec2 r = vec2(length(along*vec2(1.38, 0.80)), length(along*vec2(1.15, 0.92)));
    vec2 q = log(r/vec2(5.8, 32.0))/vec2(0.74, 0.75);
    // Log-normal energy per octave. Normalize sum(amplitude^2) over k to 1.
    vec2 amplitude = vec2(0.30768048, 0.29954363)*exp(-0.25*q*q)/r;
    return vec4(amplitude.x*gaussianMode(index, 158u), amplitude.y*gaussianMode(index, 426u));
}
#endif

void main() {
    int line = int(gl_WorkGroupID.x);
    // The rows and columns are separate dispatches. A complete column
    // fits in shared memory, so reusing the row image cannot overwrite a
    // neighbouring workgroup's input.
    for (int j = indexInLine(); j<FFT_SIZE; j += FFT_LANES) {
#ifdef WEATHER_SPECTRUM
        stages[j] = spectrum(ivec2(j, line));
#else
        stages[j] = imageLoad(weatherMap, ivec2(line, j));
#endif
    }
    int result = inverseFFT();
    for (int j = indexInLine(); j<FFT_SIZE; j += FFT_LANES) {
        vec4 f = stages[result+j];
#ifdef WEATHER_SPECTRUM
        imageStore(weatherMap, ivec2(j, line), f);
#else
        vec2 state = vec2(0.44, 0.47)+vec2(0.161, 0.191)*f.xy+vec2(0.094, 0.076)*f.zw;
        imageStore(weatherMap, ivec2(line, j), vec4(state, 0.32*f.zw));
#endif
    }
}
