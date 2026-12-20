#ifndef KV_WEATHER
#define KV_WEATHER
#include "/lib/view.glsl"
float airNoise(vec2 p){
    vec2 a=floor(p),f=fract(p);
    f=f*f*(3.-2.*f);
    return mix(mix(hash12(a),hash12(a+vec2(1.,0.)),f.x),
               mix(hash12(a+vec2(0.,1.)),hash12(a+vec2(1.)),f.x),f.y);
}
#include "/lib/cloud/state.glsl"
#include "/lib/cloud/plane.glsl"
uniform sampler2D cloudShadowTex;
vec2 windOffset(){return CLOUD_WIND*cloudClock;}
float cloudShadow(vec3 local) {
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec3 light=keyDir();
    float yWorld=cameraPosition.y+local.y;
    if(yWorld>=CLOUD_BASE+CLOUD_EXTENT || light.y<=.04) return 1.;

    vec2 uv = (local*cloudPlane(light))/(CLOUD_PITCH*vec2(textureSize(cloudShadowTex,0)));
    float weight = 1.-smoothstep(.38,.50,length(uv));
    vec4 t = textureLod(cloudShadowTex,.5+uv,0.);
    float y = max(0.,yWorld-CLOUD_BASE);
    vec4 levels = CLOUD_LEVELS;
    vec4 w = clamp((y-levels)/(vec4(levels.yzw,CLOUD_EXTENT)-levels),0.,1.);
    float visibility = mix(t.r,t.g,w.x);
    visibility = mix(visibility,t.b,w.y);
    visibility = mix(visibility,t.a,w.z);
    visibility = mix(visibility,1.,w.w);
    float strength = .90*smoothstep(.04,.085,light.y)*(1.-.36*rainStrength);
    return mix(1.,visibility,strength*weight*KV_CLOUD_SHADOW);
#else
    return 1.;
#endif
}
#endif
