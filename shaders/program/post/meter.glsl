#include "/lib/core/view.glsl"
uniform sampler2D colortex10;
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(1,1,1);
layout(std430, binding = KV_BIND_METER) buffer Meter { vec4 exposure; };
// One workgroup meters a stratified 128 x 72 subset of linear scene light.
// Histogram clipping limits the influence of small emitters and dark borders.
shared uint bins[64];
void main() {
    uint lane = gl_LocalInvocationIndex;
    bins[lane] = 0u;
    barrier();
    for (int i = 0; i<144; i++) {
        ivec2 xy = ivec2(gl_LocalInvocationID.xy)+8*ivec2(i&15, i>>4);
        vec2 uv = (vec2(xy)+0.5)/vec2(128, 72);
        float y = luminance(textureLod(colortex10, uv, 0.0).rgb);
        float bin = clamp((log2(max(1e-5, y))+12.0)*4.0, 0.0, 63.0);
        atomicAdd(bins[uint(bin)], 1u);
    }
    barrier();
    if (lane != 0u) return;
    const float total = 128.0*72.0;
    float cdf = 0.0;
    float average = 0.0;
    for (int i = 0; i<64; i++) {
        float stepSize = float(bins[i])/total;
        float support = max(0.0, min(cdf+stepSize, 0.88)-max(cdf, 0.12));
        average += support*((float(i)+0.5)*0.25-12.0);
        cdf += stepSize;
    }
    average /= 0.76;

    float s = sunDir().y;
    float night = 1.0-smoothstep(-0.19, 0.04, s);
    float d = (s+0.018)/(s<-0.018 ? 0.063 : 0.119);
    float prior = log2(mix(0.87, 1.45, night)+3.75*exp(-d*d));
    float key = mix(-3.49, -4.6, night);
    float aim = clamp(mix(prior, key-average, 0.57), -0.75, 3.15);
#ifdef KV_NETHER
    aim = clamp(mix(0.96, -4.40-average, 0.40), -0.65, 3.48);
#elif defined(KV_END)
    aim = clamp(mix(1.05, -4.85-average, 0.20), 0.7, 1.96);
#endif
    // Keep adapting through local scene edits. Only discontinuous cameras
    // and render target changes invalidate the previous meter reading.
    float ev = aim;
    if (frameCounter>1 && length(cameraPosition-previousCameraPosition)<12.0) {
        float old = exposure.x;
        float rate = aim>old ? 2.12 : 4.35;
        // A short flash should not dim the frames immediately after it.
        ev = lightningBoltPosition.w>0.0 ? old : mix(aim, old, exp(-frameTime*rate));
    }
    exposure = vec4(ev, average, aim, frameTime);
}
