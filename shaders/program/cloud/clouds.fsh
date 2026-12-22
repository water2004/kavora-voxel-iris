#include "/lib/cloud/screen.glsl"
#include "/lib/cloud/cloud_ray.glsl"
#include "/lib/post/fog.glsl"
in vec2 uv;
uniform sampler2D colortex14;
/* RENDERTARGETS: 14,15 */
layout(location = 0) out vec4 layer;
layout(location = 1) out vec2 depths;
void main() {
    vec2 physical = uv+cloudOffset()/vec2(textureSize(colortex14, 0))+currentJitter();
    float stop = cloudEndpoint(physical);
    vec3 ray = worldRay(physical);
    float spatial = hash12(floor(gl_FragCoord.xy));
    float animated = fract(spatial+0.618033989*float(frameCounter&63));
    vec2 offset = temporalEnabled>0.5 ? 0.07+0.86*vec2(animated, spatial) : vec2(0.5);
    float t = 0.0;
#ifdef KV_CLOUDS
    layer = traceClouds(ray, stop, offset, false, t);
    if (layer.a>0.0) {
        vec4 mist = fogAt(physical, t);
        layer.rgb = mist.a*layer.rgb+mist.rgb*layer.a;
    }
#else
    layer = vec4(0.0);
#endif
    depths = vec2(t, stop);
}
