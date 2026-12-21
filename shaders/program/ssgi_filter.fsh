#include "/lib/dimensions.glsl"
in vec2 uv;
uniform sampler2D colortex3,colortex12;
/* RENDERTARGETS: 12 */
layout(location=0) out vec4 filtered;

#ifndef SSGI_FILTER_STRIDE
#define SSGI_FILTER_STRIDE 1.
#endif

float linearZ(vec2 coord) {
    float z=textureLod(depthtex1,coord,0.).r;
    if(z>=1.) return 1e5;
    float ndcZ=z*2.-1.;
    return -(gbufferProjectionInverse[2].z*ndcZ+gbufferProjectionInverse[3].z)
         /  (gbufferProjectionInverse[2].w*ndcZ+gbufferProjectionInverse[3].w);
}

vec3 geoNormalAt(vec2 coord,ivec2 fullSize) {
    ivec2 px=clamp(ivec2(coord*vec2(fullSize)),ivec2(0),fullSize-1);
    return octDecode(texelFetch(colortex3,px,0).xy);
}

void main() {
#ifndef KV_SSGI
    filtered=vec4(0.);
    return;
#else
    vec4 center=textureLod(colortex12,uv,0.);
    float z0=linearZ(uv);
    if(z0>48.){
        filtered=center;
        return;
    }
    ivec2 fullSize=textureSize(colortex3,0);
    ivec2 centerPx=clamp(ivec2(uv*vec2(fullSize)),ivec2(0),fullSize-1);
    vec4 centerMeta=texelFetch(colortex3,centerPx,0);
    int id0=int(round(centerMeta.z*65535.))>>8;
    bool foliage0=id0==10 || id0==2;
    vec3 n0=octDecode(centerMeta.xy);
    vec2 texel=1./vec2(textureSize(colortex12,0));
    float depthScale=1./max(.06,(foliage0 ? .12 : .05)*z0);

    vec4 sum=center;
    float weightSum=1.;
    // A-Trous edge-preserving bilateral filter using geometric face normals.
    // Crossed foliage blades share samples across their clump while respecting depth edges.
    for(int y=-1;y<=1;y++){
        for(int x=-1;x<=1;x++){
            if(x==0 && y==0) continue;
            vec2 tc=uv+vec2(float(x),float(y))*texel*SSGI_FILTER_STRIDE;
            if(any(lessThan(tc,vec2(0.))) || any(greaterThan(tc,vec2(1.)))) continue;
            float z=linearZ(tc);
            float wz=exp(-abs(z-z0)*depthScale);
            ivec2 px=clamp(ivec2(tc*vec2(fullSize)),ivec2(0),fullSize-1);
            vec4 tapMeta=texelFetch(colortex3,px,0);
            int tapId=int(round(tapMeta.z*65535.))>>8;
            vec3 n=octDecode(tapMeta.xy);
            float nd=max(0.,dot(n,n0));
            float wn=foliage0 ? ((tapId==10 || tapId==2) ? (.55+.45*nd) : .35+.35*nd)
                              : pow(nd,12.);
            float ws=x!=0 && y!=0 ? .5 : .75;
            float w=ws*wz*wn;
            if(w<1e-4) continue;
            sum+=textureLod(colortex12,tc,0.)*w;
            weightSum+=w;
        }
    }
    filtered=sum/weightSum;
#endif
}
