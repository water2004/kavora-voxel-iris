layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(128,2,1);
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WIND) writeonly buffer WindTranspose { uvec2 coefficients[]; };
uniform float frameTimeCounter;
#include "/program/water/common_wind.glsl"

uint waveSeed(uvec2 p) {
    uint x = p.x*0x79a84debu+p.y*0x41749f01u;
    x = (x^(x>>16))*0x7feb352du;
    x = (x^(x>>15))*0x846ca68bu;
    return x^(x>>16);
}

vec4 coefficient(ivec2 index, int band) {
    if (all(equal(index, ivec2(0))) || any(equal(index, ivec2(64)))) return vec4(0.0);
    ivec2 mode = ((index+64)&127)-64;
    float tile = band == 0 ? 64.0 : 16.0;
    vec2 k = vec2(mode)*(tauWave/tile);
    float frequency = length(k);
    float wind = dot(k, vec2(0.864, 0.5035))/frequency;
    // A directed log-normal distribution of variance per log(k).
    // Normalize sum(|h|^2) over non-Nyquist modes to 4 cm and 1 cm RMS.
    float peak = tauWave/(band == 0 ? 9.0 : 2.2);
    float u = log(frequency/peak)/(band == 0 ? 0.56 : 0.55);
    float scale = band == 0 ? 0.00195691 : 0.00197461;
    float amount = scale*exp(-0.25*u*u)*(0.24+0.76*wind*wind)/frequency;
    // One random phase per conjugate pair. Advect the modes in the wind
    // direction, quantizing dispersion to a seamless 256-second loop.
    float signK = wind<0.0 ? -1.0 : 1.0;
    uvec2 canonical = uvec2(mode*int(signK)+64+band*128);
    float phase = float(waveSeed(canonical)>>8)*(tauWave/16777216.0);
    float speed = signK*round(sqrt(9.81*frequency)*(256.0/tauWave))*(tauWave/256.0);
    float angle = signK*phase-speed*mod(frameTimeCounter, 256.0);
    vec2 h = amount*vec2(cos(angle), sin(angle));
    return vec4((1.0+speed)*h, multiply(h, vec2(-k.y, k.x)));
}

void main() {
    int band = int(gl_WorkGroupID.y);
    int row = int(gl_WorkGroupID.x);
    int lane = indexInLine();
    inverseLine(coefficient(ivec2(lane, row), band), coefficient(ivec2(lane+64, row), band));
    // Transposed scratch keeps both read stages contiguous.
    coefficients[row+128*(lane+128*band)] = storeHalf4(transformed(lane));
    coefficients[row+128*(lane+64+128*band)] = storeHalf4(transformed(lane+64));
}
