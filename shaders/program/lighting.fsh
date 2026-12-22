#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/sky.glsl"
#include "/lib/weather.glsl"
in vec2 uv;
uniform sampler2D colortex0,colortex1,colortex2,colortex3,colortex12;
/* RENDERTARGETS: 6,0,2 */
layout(location=1) out vec4 camera;
layout(location=2) out vec4 reflected;
layout(location=0) out vec4 lit;

#ifdef KV_SSGI
vec4 sampleSSGI(vec2 coord,float dist,vec3 geoN,bool foliage) {
    if(dist>45.) return vec4(0.);
    vec2 halfSize=vec2(textureSize(colortex12,0));
    ivec2 fullSize=ivec2(renderSize());
    vec2 pos=coord*halfSize-.5;
    vec2 base=(floor(pos)+.5)/halfSize;
    vec2 stepUv=1./halfSize;
    float depthScale=1./max(.06,(foliage ? .12 : .06)*dist);
    float pz=gbufferProjectionInverse[2].z, p3z=gbufferProjectionInverse[3].z;
    float pw=gbufferProjectionInverse[2].w, p3w=gbufferProjectionInverse[3].w;
    vec4 sum=vec4(0.);
    float wSum=0.;
    for(int y=0;y<=1;y++) for(int x=0;x<=1;x++){
        vec2 tc=clamp(base+vec2(float(x),float(y))*stepUv,stepUv*.5,1.-stepUv*.5);
        float z=textureLod(depthtex1,sceneUV(tc),0.).r;
        if(z>=1.) continue;
        float ndcZ=z*2.-1.;
        float d=-(pz*ndcZ+p3z)/(pw*ndcZ+p3w);
        ivec2 px=clamp(ivec2(tc*vec2(fullSize)),ivec2(0),fullSize-1);
        vec3 n=octDecode(texelFetch(colortex3,px,0).xy);
        float nd=max(0.,dot(n,geoN));
        float wn=foliage ? (.5+.5*nd) : pow(nd,8.);
        float w=exp(-abs(d-dist)*depthScale)*wn;
        sum+=textureLod(colortex12,tc,0.)*w;
        wSum+=w;
    }
    return wSum>1e-4 ? sum/wSum : textureLod(colortex12,coord,0.);
}
#endif
void main() {
    vec3 p;
    if(!surfaceAt(uv,false,p)){
        lit=vec4(skyRadiance(worldRay(uv)),0.);
        camera=lit;
        reflected=vec4(0.);
        return;
    }
    vec4 base=textureLod(colortex0,sceneUV(uv),0.);
    vec4 info=textureLod(colortex1,sceneUV(uv),0.);
    vec4 meta=texelFetch(colortex3,ivec2(gl_FragCoord.xy),0);
    vec3 n=octDecode(meta.xy),v=normalize(-p);
    vec3 ns=octDecode(info.xy);
    int id=int(round(meta.z*65535.))>>8;
    vec4 s=textureLod(colortex2,sceneUV(uv),0.);
    int source=int(round(meta.w*65535.));
    float level=float(source&15)/15.;
    float opening=info.w;
#ifdef KV_END
    opening=1.;
#endif
    float depth=0.;
    bool water=id!=32 && interfaceAt(uv).material==14;
#ifdef KV_OVERWORLD
    if(id!=32){
        if(isEyeInWater==1 && !water) depth=max(.05,-p.y);
        else if(isEyeInWater!=1 && water){
            vec3 front;
            if(surfaceAt(uv,true,front)) depth=max(0.,front.y-p.y);
        }
    }
#endif
    vec4 ssgi=vec4(0.);
#ifdef KV_SSGI
    if(id!=32) ssgi=sampleSSGI(uv,length(p),n,id==10 || id==2);
#endif
    Receiver hit=Receiver(p,n,ns,base.rgb,s,id,base.a,float((source>>4)&255)/255.,opening,level,info.z,depth,float(source>>12)/15.,ssgi);
    Shading result=shadeSurface(hit,v,false,water);
    vec3 c=result.outgoing;
#if KV_DEBUG == 1
    c=base.rgb*base.rgb;
#elif KV_DEBUG == 2
    c=.5+.5*ns;
#elif KV_DEBUG == 3
    c=result.transmittance;
#elif KV_DEBUG == 4
    c=cellFlux(p+.48*n);
#elif KV_DEBUG == 5
    c=vec3(info.zw,level);
#elif KV_DEBUG == 6
    c=s.rgb;
#elif KV_DEBUG == 7
    c=vec3(.03,.12,.35);
#ifdef VOXY
    if(textureLod(depthtex1,sceneUV(uv),0.).r>=1.) c=vec3(.03,.87,.25);
#endif
#endif
    lit=vec4(c,result.roughness);
    camera=vec4(result.camera,1.);
    reflected=vec4(sqrt(result.sharp),result.film);
}
