#ifndef KV_DAYLIGHT
#define KV_DAYLIGHT
#include "/lib/core/cell.glsl"
#include "/lib/surface/finish.glsl"
#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/light/field.glsl"
uniform sampler2D shadowtex0, shadowtex1, shadowcolor0;
uniform mat4 shadowModelView, shadowProjection;
vec3 atmosphericBeam() {
#ifdef KV_OVERWORLD
    return airLight(dot(sunDir(), keyDir())>0.0?0:1)/AIR_PI;
#elif defined(KV_END)
    return airLight(7);
#else
    return vec3(0.0);
#endif
}
// A surface gain. Do not feed it back into exposure through the sky,
// in-scattering, bounce light or the independent lunar beam.
vec3 keyLight() {
    vec3 beam = atmosphericBeam();
#ifdef KV_OVERWORLD
    if (dot(sunDir(), keyDir())>0.0) beam *= 1.5*KV_SUN;
#endif
    return beam;
}
vec3 skyIrradiance() {
#ifdef KV_OVERWORLD
    return max(airLight(6), vec3(0.005, 0.009, 0.018))*KV_SKY*skyReturn(viewerClimate());
#elif defined(KV_NETHER)
    return vec3(0.0);
#else
    return airLight(6)*KV_SKY;
#endif
}
#ifdef KV_END
mat3 endGradient() {
    return 0.75*KV_SKY*mat3(airLight(0)-airLight(1), airLight(2)-airLight(3), airLight(4)-airLight(5));
}
#endif
vec3 ambientSky(vec3 n, float open) {
#ifdef KV_END
    vec3 dome = n.x*n.x*airLight(int(n.x<0.0))
             +n.y*n.y*airLight(2+int(n.y<0.0))
             +n.z*n.z*airLight(4+int(n.z<0.0));
    return dome*KV_SKY;
#else
    vec3 sky = skyIrradiance();
    vec3 ground = sky*vec3(0.19, 0.23, 0.17)+atmosphericBeam()*min(0.10, max(0.0, keyDir().y)*0.10);
    return mix(ground, sky*0.82, 0.5+0.5*n.y)*open*open;
#endif
}
float shadowBilinear(sampler2D map, vec2 tc, float z, float texel) {
    vec2 pos = tc/texel-0.5;
    vec2 f = fract(pos);
    vec4 d = textureGather(map, (floor(pos)+1.0)*texel, 0);
    vec4 lit = vec4(greaterThanEqual(d, vec4(z)));
    return mix(mix(lit.w, lit.z, f.x), mix(lit.x, lit.y, f.x), f.y);
}
vec3 shadowAt(vec3 p, vec3 n, int taps) {
#ifndef KV_OVERWORLD
    return vec3(1.0);
#else
    vec3 q = (shadowProjection*shadowModelView*vec4(p+n*0.028, 1.0)).xyz;
    float stretch = 0.16+0.84*length(q.xy);
    q.xy /= stretch;
    q.z *= 0.35;
    float fade = smoothstep(0.89, 0.995, max(abs(q.x), abs(q.y)));
    if (fade >= 1.0 || abs(q.z) >= 1.0) return vec3(1.0);
    q = q*0.5+0.5;
    q.z -= 0.000055+0.000165*stretch;
    if (taps <= 1) {
        float a = textureLod(shadowtex0, q.xy, 0.0).r;
        vec3 s = q.z <= a ? vec3(1.0) : (q.z <= textureLod(shadowtex1, q.xy, 0.0).r ? textureLod(shadowcolor0, q.xy, 0.0).rgb : vec3(0.0));
        return mix(s, vec3(1.0), fade);
    }
    float texel = 1.0/float(textureSize(shadowtex1, 0).x);
    float jitter = hash12(q.xy*4096.0+float(frameCounter&63)*vec2(17.13, 31.71));
    float baseAngle = jitter*6.2831853;
    float search = texel*clamp(3.2/max(stretch, 0.35), 2.2, 6.0);
    float blockerSum = 0.0;
    int blockers = 0;
    for (int i = 0; i<4; i++) {
        float phi = baseAngle+float(i)*2.399963;
        vec2 tc = q.xy+vec2(cos(phi), sin(phi))*sqrt((float(i)+0.5)*0.25)*search;
        float d = textureLod(shadowtex1, tc, 0.0).r;
        if (d<q.z) { blockerSum += d; blockers++; }
    }
    float gap = blockers>0 ? max(0.0, q.z-blockerSum/float(blockers)) : 0.0;
    float radius = texel*(0.95+clamp(gap*175.0, 0.0, 5.5))*KV_SHADOW_SOFTNESS;
    vec3 tr = vec3(0.0);
    for (int i = 0; i<taps; i++) {
        float phi = baseAngle+float(i)*2.399963;
        vec2 tc = q.xy+vec2(cos(phi), sin(phi))*sqrt((float(i)+0.5)/float(taps))*radius;
        float a = shadowBilinear(shadowtex0, tc, q.z, texel);
        if (a >= 0.999) tr += 1.0;
        else {
            float b = shadowBilinear(shadowtex1, tc, q.z, texel);
            tr += a+max(0.0, b-a)*textureLod(shadowcolor0, tc, 0.0).rgb;
        }
    }
    return mix(tr/float(taps), vec3(1.0), fade);
#endif
}
#endif
