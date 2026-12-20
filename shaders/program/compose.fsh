#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/sky.glsl"
#include "/lib/weather.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/resolve.glsl"
#else
uniform sampler2D colortex5;
#endif
in vec2 uv;
uniform sampler2D colortex0,colortex1,colortex2,colortex3,colortex4,colortex6,colortex8;
#include "/lib/optics.glsl"
#include "/lib/mist.glsl"
/* RENDERTARGETS: 7 */
layout(location=0) out vec4 result;
void main(){
    vec4 opaque=textureLod(colortex6,uv,0.);
    vec3 hdr=opaque.rgb;
    vec3 ray=worldRay(uv);
    vec3 p,bottom;
    bool surface=surfaceAt(uv,true,p);
    bool hasBottom=surfaceAt(uv,false,bottom);
    vec4 front=textureLod(colortex5,uv,0.);
    vec4 face=textureLod(colortex3,uv,0.);
    float range=surface?length(p):0.;
    float tag=surface ? 1. : -1.;
#if KV_DEBUG == 0
#if defined(KV_OVERWORLD) && defined(KV_CLOUDS)
    vec4 cloud=resolveCloud(uv);
    if(!surface && cloud.a>.001) tag=-1.-4096./max(1.,textureLod(colortex13,uv,0.).x);
    hdr=cloud.rgb+(1.-cloud.a)*hdr;
#endif
    float opening=hasBottom?textureLod(colortex1,uv,0.).w:1.;
    bool hand=round(face.z*255.)==32.;
    if(surface && (hand || round(face.z*255.)==16.)) tag=.5;
    if(surface && front.z>0. && !hand){
        vec4 glass=textureLod(colortex4,uv,0.);
        float depth=hasBottom?length(bottom-p):0.;
        opening=front.w;
        float parallax;
        hdr=interfaceRadiance(hdr,p,ray,octDecode(front.xy),int(round(front.z*255.)),opening,glass,depth,parallax);
        tag=round(front.z*255.)==14. ? 2.+parallax : 4.;
    }else if(surface && hasBottom && opaque.a<.48 && !hand) hdr=gloss(hdr,p,ray,opaque.a,face);
    vec4 overlay=textureLod(colortex8,uv,0.);
    hdr=hdr*(1.-overlay.a)+overlay.rgb;
    if(!hand) hdr=cameraMedium(hdr,ray,surface?range:fogRange(float(fogSteps)),surface);
#endif
    result=vec4(clamp(hdr,vec3(0.),vec3(4096.)),tag);
}
