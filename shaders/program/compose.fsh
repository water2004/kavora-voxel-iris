#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/sky.glsl"
#include "/lib/weather.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/resolve.glsl"
#endif
in vec2 uv;
uniform sampler2D colortex0,colortex1,colortex2,colortex3,colortex4,colortex6,colortex8;
#include "/lib/optics.glsl"
#include "/lib/mist.glsl"
/* RENDERTARGETS: 7 */
layout(location=0) out vec4 result;
void main(){
    vec4 opaque=textureLod(colortex6,sceneUV(uv),0.);
    vec3 hdr=opaque.rgb;
#if KV_DEBUG == 0
    hdr=texelFetch(colortex0,ivec2(gl_FragCoord.xy),0).rgb;
#endif
    vec3 ray=worldRay(uv);
    vec3 p,bottom;
    bool surface=surfaceAt(uv,true,p);
    bool hasBottom=surfaceAt(uv,false,bottom);
    InterfaceLayer front=interfaceAt(uv);
    vec4 face=texelFetch(colortex3,ivec2(gl_FragCoord.xy),0);
    float range=surface?length(p):0.;
    float tag=surface ? 1. : -1.;
#if KV_DEBUG == 0
    int faceId=int(round(face.z*65535.))>>8;
    bool hand=faceId==32;
    if(surface && (hand || faceId==16)) tag=.5;
    bool hasInterface=surface && front.material!=0 && !hand;
    bool water=hasInterface && front.material==14;
    bool pane=hasInterface && !water;
#if defined(KV_OVERWORLD) && defined(KV_CLOUDS)
    // Resolve visibility behind a pane before tracing its own reflection.
    // The first segment to the pane will be integrated by cameraMedium.
    if(pane && isEyeInWater==0){
        float t;
        vec4 layer=resolveCloud(uv,t);
        vec4 mist=fogAt(uv,range);
        vec3 behind=max(vec3(0.),layer.rgb-mist.rgb*layer.a)/max(.001,mist.a);
        hdr=behind+(1.-layer.a)*hdr;
    }
#endif
    if(hasInterface){
        vec4 glass=texelFetch(colortex4,ivec2(gl_FragCoord.xy),0);
        if(water) hdr=opaque.rgb;
        vec3 normal=octDecode(front.normal);
        float depth=hasBottom && dot(bottom-p,ray)>0. && (!water || dot(bottom-p,normal)<0.) ? length(bottom-p) : 0.;
        float parallax;
        hdr=interfaceRadiance(hdr,p,ray,normal,front.material,front.sky,glass,depth,parallax);
        tag=water ? 2.+parallax : 4.;
    }else if(surface && hasBottom && opaque.a<.56 && !hand) hdr=gloss(hdr,p,ray,face);
    if(!hand){
        float surfaceSky=surface ? (hasInterface ? front.sky : textureLod(colortex1,sceneUV(uv),0.).w) : 1.;
        hdr=cameraMedium(hdr,ray,surface?range:fogRange(float(fogSteps)),surface,surfaceSky);
    }
#if defined(KV_OVERWORLD) && defined(KV_CLOUDS)
    if(!hand && !pane && isEyeInWater==0){
        float t;
        vec4 cloud=resolveCloud(uv,t);
        bool hidden=tag==1. && cloud.a>.85 && t*1.3<range;
        if(t>0. && ((!surface && cloud.a>.01) || hidden)){
            float covered=luminance(cloud.rgb);
            float portion=covered/max(.00001,covered+luminance(hdr)*(1.-cloud.a));
            float m=4096.*portion*cloud.a/max(t,1.);
            if(m>.0005) tag=-1.-m;
        }
        hdr=cloud.rgb+(1.-cloud.a)*hdr;
    }
#endif
    vec4 overlay=textureLod(colortex8,sceneUV(uv),0.);
    hdr=hdr*(1.-saturate(overlay.a))+overlay.rgb;
#endif
    result=vec4(clamp(hdr,vec3(0.),vec3(4096.)),tag);
}
