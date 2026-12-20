#ifndef KV_DAYLIGHT
#define KV_DAYLIGHT
#include "/lib/cell.glsl"
#include "/lib/finish.glsl"
#include "/lib/sky_air.glsl"
#include "/lib/climate.glsl"
#include "/lib/light/field.glsl"
uniform sampler2D shadowtex0,shadowtex1,shadowcolor0;
uniform mat4 shadowModelView,shadowProjection;
uniform int heldBlockLightValue,heldBlockLightValue2,heldItemId,heldItemId2;
vec3 keyLight(){
#ifdef KV_OVERWORLD
    return airLight(dot(sunDir(),keyDir())>0.?0:1)/AIR_PI;
#elif defined(KV_END)
    return vec3(.23,.21,.39);
#else
    return vec3(.0);
#endif
}
vec3 skyIrradiance() {
#ifdef KV_OVERWORLD
    return max(airLight(6),vec3(.005,.009,.018))*KV_SKY*skyReturn(viewerClimate());
#elif defined(KV_NETHER)
    return .025+fogColor*fogColor*.56;
#else
    return vec3(.085,.072,.146);
#endif
}
vec3 shadowAt(vec3 p,vec3 n,int taps) {
#ifndef KV_OVERWORLD
    return vec3(1.);
#else
    vec3 q=(shadowProjection*shadowModelView*vec4(p+n*.028,1.)).xyz;
    float stretch=.16+.84*length(q.xy);
    q.xy/=stretch;
    q.z*=.35;
    float fade=smoothstep(.89,.995,max(abs(q.x),abs(q.y)));
    if(fade>=1. || abs(q.z)>=1.) return vec3(1.);
    q=q*.5+.5;
    q.z-=.000055+.000165*stretch;
    vec3 tr=vec3(0.);
    vec3 world=p+mod(cameraPosition,256.);
    float angle=hash12(floor(world.xz*32.)+floor(world.y*31.)) * 6.28318;
    float texel=1./float(textureSize(shadowtex1,0).x);
    float blocker=textureLod(shadowtex1,q.xy,0.).r;
    float radius=texel*(1.15+clamp((q.z-blocker)*120.,0.,3.));
    for(int i=0;i<taps;i++){
        float phi=angle+float(i)*2.399963;
        vec2 tc=q.xy+vec2(cos(phi),sin(phi))*sqrt(float(i)/float(taps))*radius;
        float a=textureLod(shadowtex0,tc,0.).r;
        if(q.z<=a) tr+=1.;
        else if(q.z<=textureLod(shadowtex1,tc,0.).r) tr+=textureLod(shadowcolor0,tc,0.).rgb;
    }
    return mix(tr/float(taps),vec3(1.),fade);
#endif
}
#endif
