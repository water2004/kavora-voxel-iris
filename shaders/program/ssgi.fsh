#include "/lib/dimensions.glsl"
in vec2 uv;
uniform sampler2D colortex3,colortex10,shadowRanks;
#ifdef KV_UPSCALE
uniform sampler2D colortex18;
#endif
/* RENDERTARGETS: 12 */
layout(location=0) out vec4 ssgi;

float viewDepthAt(vec2 coord) {
    float z=textureLod(depthtex1,sceneUV(coord),0.).r;
    if(z>=1. || z<.56) return -1e5;
    float ndcZ=z*2.-1.;
    return (gbufferProjectionInverse[2].z*ndcZ+gbufferProjectionInverse[3].z)
         / (gbufferProjectionInverse[2].w*ndcZ+gbufferProjectionInverse[3].w);
}

void main() {
    ssgi=vec4(0.);
#ifdef KV_SSGI
    vec3 p;
    if(!surfaceAt(uv,false,p)) return;
    ivec2 fullSize=ivec2(renderSize());
    ivec2 fullPx=clamp(ivec2(uv*vec2(fullSize)),ivec2(0),fullSize-1);
    vec4 meta=texelFetch(colortex3,fullPx,0);
    int id=int(round(meta.z*65535.))>>8;
    if(id==32) return;
    bool foliage=id==10 || id==2;

    float camDist=length(p);
    float rangeFade=1.-smoothstep(28.,44.,camDist);
    if(rangeFade<=0.) return;

    // Trace in the geometric face hemisphere so normal/POM bumps do not break spatial filtering.
    // Bias thin foliage hemispheres upward so crossed blades gather smooth omnidirectional bounce.
    vec3 n=octDecode(meta.xy);
    if(foliage) n=safeUnit(mix(n,vec3(0.,1.,0.),.65));
    vec3 vPos=(gbufferModelView*vec4(p,1.)).xyz;
    vec3 vN=safeUnit(mat3(gbufferModelView)*n);

    vec3 up=abs(vN.z)<.95 ? vec3(0.,0.,1.) : vec3(1.,0.,0.);
    vec3 T=normalize(cross(up,vN));
    vec3 B=cross(vN,T);

    vec3 origin=vPos+vN*(.028+.004*camDist);
    vec2 cj=currentJitter();
    vec3 camDelta=cameraPosition-previousCameraPosition;
    bool validHistory=frameCounter>1 && length(camDelta)<12.;

    const int RAYS=4;
    const int STEPS=8;
    const float MAX_DIST=2.4;

    // Blue-noise spatiotemporal offsets cancel cleanly under spatial filtering + TAA.
    ivec2 px=ivec2(gl_FragCoord.xy);
    vec2 rank=texelFetch(shadowRanks,px%textureSize(shadowRanks,0),0).rg;
    vec2 bn=fract((rank*255.+.5)/256.+float(frameCounter&63)*vec2(.75487767,.56984029));

    vec3 bounce=vec3(0.);
    float occ=0.;

    for(int r=0;r<RAYS;r++){
        float u1=fract(bn.x+float(r)*.25);
        float u2=fract(bn.y+float(r)*.61803398);
        float phi=u1*6.2831853;
        float sinT=sqrt(u2);
        float cosT=sqrt(max(0.,1.-u2));
        vec3 vDir=T*(cos(phi)*sinT)+B*(sin(phi)*sinT)+vN*cosT;

        float stepNoise=fract(bn.x+bn.y+float(r)*.381966);
        for(int i=0;i<STEPS;i++){
            float t=(float(i)+.25+.75*stepNoise)/float(STEPS);
            float dist=mix(t,t*t,.55)*MAX_DIST;
            vec3 sampleView=origin+vDir*dist;
            if(sampleView.z>=-.05) break;

            vec4 clip=gbufferProjection*vec4(sampleView,1.);
            vec2 tc=clip.xy/max(clip.w,1e-5)*.5+.5+cj;
            if(any(lessThan(tc,vec2(0.))) || any(greaterThan(tc,vec2(1.)))) break;

            float hitZ=viewDepthAt(tc);
            if(hitZ<-1e4) continue;

            float diff=hitZ-sampleView.z;
            float thick=.12+.14*dist+.015*camDist;
            if(diff>.016 && diff<thick){
                float w=1.-smoothstep(.55,1.,t);
                occ+=w;
                if(validHistory){
                    vec3 hitView=sampleView*(hitZ/sampleView.z);
                    vec3 hitWorld=(gbufferModelViewInverse*vec4(hitView,1.)).xyz;
                    vec3 hitPrev=hitWorld+camDelta;
                    vec4 oldClip=gbufferPreviousProjection*gbufferPreviousModelView*vec4(hitPrev,1.);
                    vec2 oldUV=oldClip.xy/max(oldClip.w,1e-4)*.5+.5;
                    if(oldClip.w>0. && all(greaterThan(oldUV,vec2(0.))) && all(lessThan(oldUV,vec2(1.)))){
                        vec4 prev=textureLod(colortex10,oldUV,0.);
#ifdef KV_UPSCALE
                        float prevRange=textureLod(colortex18,oldUV,0.).r;
#else
                        float prevRange=prev.w;
#endif
                        float expectedRange=length(hitPrev);
                        if(prevRange>0. && abs(prevRange-expectedRange)<max(.25,.18*expectedRange)){
                            vec3 rad=max(prev.rgb,vec3(0.));
                            // Soft firefly clamp suppresses variance spikes from adjacent emissive faces.
                            float lum=luminance(rad);
                            if(lum>1.8) rad*=1.8/lum;
                            bounce+=rad*w;
                        }
                    }
                }
                break;
            }
        }
    }

    bounce/=float(RAYS);
    occ/=float(RAYS);
    ssgi=vec4(bounce*rangeFade,clamp(occ*rangeFade,0.,1.));
#endif
}
