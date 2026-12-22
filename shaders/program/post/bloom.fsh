#include "/lib/core/view.glsl"
#include "/lib/post/local_exposure.glsl"
in vec2 uv;
uniform sampler2D colortex10;
#ifdef KV_VERTICAL
uniform sampler2D colortex11;
/* RENDERTARGETS: 12 */
#else
/* RENDERTARGETS: 11 */
#endif
layout(location = 0) out vec4 glow;
void main() {
    vec3 light = vec3(0.0);
    float w = 0.0;
    float guide = 0.0;
    for (int i = -6; i <= 6; i++) {
        float x = float(i);
        float tap = exp(-x*x*0.083);
#ifdef KV_VERTICAL
        vec3 c = textureLod(colortex11, uv+vec2(0.0, x*3.0/viewHeight), 0.0).rgb;
#else
        vec3 c = textureLod(colortex10, uv+vec2(x*3.0/viewWidth, 0.0), 0.0).rgb;
        if (i == 0) guide = logLight(c);
        c = bloomFlux(c);
#endif
        light += tap*c;
        w += tap;
    }
#ifdef KV_VERTICAL
    guide = textureLod(colortex11, uv, 0.0).a;
#endif
    glow = vec4(light/w, guide);
}
