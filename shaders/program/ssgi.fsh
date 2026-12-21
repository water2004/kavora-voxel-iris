#include "/lib/dimensions.glsl"
in vec2 uv;
uniform sampler2D colortex1,colortex3,colortex10;
/* RENDERTARGETS: 12 */
layout(location=0) out vec4 ssgi;

float viewDepthAt(vec2 coord) {
    float z=textureLod(depthtex1,coord,0.).r;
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
    ivec2 fullSize=textureSize(colortex3,0);
    ivec2 fullPx=clamp(ivec2(uv*vec2(fullSize)),ivec2(0),fullSize-1);
    vec4 meta=texelFetch(colortex3,fullPx,0);
    int id=int(round(meta.z*65535.))>>8;
    if(id==32) return;

    float camDist=length(p);
    float rangeFade=1.-smoothstep(28.,44.,camDist);
    if(rangeFade<=0.) return;

    vec3 n=octDecode(meta.xy);
    vec3 ns=octDecode(textureLod(colortex1,uv,0.).xy);
    vec3 vPos=(gbufferModelView*vec4(p,1.)).xyz;
    vec3 vN=safeUnit(mat3(gbufferModelView)*n);
    vec3 vNs=safeUnit(mat3(gbufferModelView)*ns);

    // Build an orthonormal tangent basis around the shading normal.
    vec3 up=abs(vNs.z)<.95 ? vec3(0.,0.,1.) : vec3(1.,0.,0.);
    vec3 T=normalize(cross(up,vNs));
    vec3 B=cross(vNs,T);

    vec3 origin=vPos+vN*(.028+.004*camDist);
    vec2 cj=currentJitter();
    vec3 camDelta=cameraPosition-previousCameraPosition;
    bool validHistory=frameCounter>1 && length(camDelta)<12.;

    const int RAYS=2;
    const int STEPS=8;
    const float MAX_DIST=2.6;

    vec2 px=gl_FragCoord.xy;
    float seedA=hash12(px+float(frameCounter&63)*vec2(17.13,31.71));
    float seedB=hash12(px*1.37+float(frameCounter&63)*vec2(23.41,11.83));

    vec3 bounce=vec3(0.);
    float occ=0.;

    for(int r=0;r<RAYS;r++){
        // Stratified cosine-weighted hemisphere directions (antithetic azimuth pair).
        float u1=fract(seedA+float(r)*.5);
        float u2=fract(seedB+float(r)*.61803398);
        float phi=u1*6.2831853;
        float sinT=sqrt(u2);
        float cosT=sqrt(max(0.,1.-u2));
        vec3 local=vec3(cos(phi)*sinT,sin(phi)*sinT,cosT);
        vec3 vDir=T*local.x+B*local.y+vNs*local.z;
        if(dot(vDir,vN)<=.02){
            local.xy=-local.xy;
            vDir=T*local.x+B*local.y+vNs*local.z;
            if(dot(vDir,vN)<=.02) vDir=normalize(vDir+vN*.35);
        }

        float stepNoise=hash12(px+vec2(float(r)*19.7,float(frameCounter&63)*7.3));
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
                    // Reconstruct exact hit point on the depth surface and reproject to colortex10.
                    vec3 hitView=sampleView*(hitZ/sampleView.z);
                    vec3 hitWorld=(gbufferModelViewInverse*vec4(hitView,1.)).xyz;
                    vec3 hitPrev=hitWorld+camDelta;
                    vec4 oldClip=gbufferPreviousProjection*gbufferPreviousModelView*vec4(hitPrev,1.);
                    vec2 oldUV=oldClip.xy/max(oldClip.w,1e-4)*.5+.5;
                    if(oldClip.w>0. && all(greaterThan(oldUV,vec2(0.))) && all(lessThan(oldUV,vec2(1.)))){
                        vec4 prev=textureLod(colortex10,oldUV,0.);
                        float prevRange=prev.w;
                        float expectedRange=length(hitPrev);
                        if(prevRange>0. && abs(prevRange-expectedRange)<max(.25,.18*expectedRange)){
                            vec3 rad=max(prev.rgb,vec3(0.));
                            // Soft firefly limiter to prevent single-pixel emissive spikes from blotching.
                            float lum=luminance(rad);
                            if(lum>3.5) rad*=3.5/lum;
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
