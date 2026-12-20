#ifndef KV_DAYLIGHT
#define KV_DAYLIGHT
#include "/lib/cell.glsl"
#include "/lib/finish.glsl"
#include "/lib/sky_air.glsl"
#include "/lib/climate.glsl"
#include "/lib/light/field.glsl"
uniform sampler2D shadowtex0,shadowtex1,shadowcolor0;
uniform mat4 shadowModelView,shadowProjection;
vec3 atmosphericBeam(){
#ifdef KV_OVERWORLD
    return airLight(dot(sunDir(),keyDir())>0.?0:1)/AIR_PI;
#elif defined(KV_END)
    return airLight(7);
#else
    return vec3(.0);
#endif
}
// A surface gain. Do not feed it back into exposure through the sky,
// in-scattering, bounce light or the independent lunar beam.
vec3 keyLight(){
    vec3 beam=atmosphericBeam();
#ifdef KV_OVERWORLD
    if(dot(sunDir(),keyDir())>0.) beam*=2.2*KV_SUN;
#endif
    return beam;
}
vec3 skyIrradiance() {
#ifdef KV_OVERWORLD
    return max(airLight(6),vec3(.005,.009,.018))*KV_SKY*skyReturn(viewerClimate());
#elif defined(KV_NETHER)
    return vec3(0.);
#else
    return airLight(6)*KV_SKY;
#endif
}
#ifdef KV_END
mat3 endGradient(){
    return .75*KV_SKY*mat3(airLight(0)-airLight(1),airLight(2)-airLight(3),airLight(4)-airLight(5));
}
#endif
vec3 ambientSky(vec3 n,float open) {
#ifdef KV_END
    vec3 dome=n.x*n.x*airLight(int(n.x<0.))
             +n.y*n.y*airLight(2+int(n.y<0.))
             +n.z*n.z*airLight(4+int(n.z<0.));
    return dome*KV_SKY;
#else
    return skyIrradiance()*(.59+.33*n.y)*open*open;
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
