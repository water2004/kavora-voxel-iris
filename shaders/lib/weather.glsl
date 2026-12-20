#ifndef KV_WEATHER
#define KV_WEATHER
#include "/lib/view.glsl"
float airNoise(vec2 p){
    vec2 a=floor(p),f=fract(p);
    f=f*f*(3.-2.*f);
    return mix(mix(hash12(a),hash12(a+vec2(1.,0.)),f.x),
               mix(hash12(a+vec2(0.,1.)),hash12(a+vec2(1.)),f.x),f.y);
}
vec2 windOffset() {
    // Integer periods in the advected weather field at the 3600 s timer wrap.
    return frameTimeCounter*vec2(8192.,8192.)*vec2(3.,1.)/3600.;
}
uniform sampler3D cloudGrid;
float condensation(vec3 q){
    if(q.y<96. || q.y>3168.) return 0.;
    float dy=q.y-96.;
    float z=2.*dy/(12.+sqrt(144.+.375*dy));
    vec2 local=fract(q.xz/8192.);
    vec4 m=textureLod(cloudGrid,vec3((local*256.+1.)/258.,z/128.),0.);
    if(m.r<.001) return 0.;
    float rh=m.a/max(.008,m.r);
    float moist=KV_COVER+.28*wetness+.21*(airNoise(q.xz/1430.)-.5);
    float liquid=m.g*smoothstep(rh-.15,rh+.075,moist);
    return max(0.,liquid-.028*(1.-m.r));
}
float sunColumn(vec3 q,vec3 k){
    return condensation(q+24.*k)*45.+condensation(q+90.*k)*93.
        +condensation(q+220.*k)*180.+condensation(q+520.*k)*380.;
}
float cloudShadow(vec3 player){
#if defined(KV_OVERWORLD) && defined(KV_CLOUDS)
    vec3 k=keyDir();
    if(k.y<.015) return 1.;
    vec3 p=player+cameraPosition;
    p.xz-=windOffset();
    float slope=1./max(.1,k.y);
    float optical=0.;
    for(int i=0;i<6;i++){
        float y=204.+float(i)*(68.+float(i)*35.);
        if(y>p.y) optical+=condensation(p+k*((y-p.y)*slope));
    }
    return mix(1.,.46+.54*exp(-optical*6.),smoothstep(.015,.23,k.y));
#else
    return 1.;
#endif
}
#endif
