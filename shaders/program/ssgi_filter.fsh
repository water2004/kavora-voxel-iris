#include "/lib/dimensions.glsl"
in vec2 uv;
uniform sampler2D colortex1,colortex12;
/* RENDERTARGETS: 12 */
layout(location=0) out vec4 filtered;

float linearZ(vec2 coord) {
    float z=textureLod(depthtex1,coord,0.).r;
    if(z>=1.) return 1e5;
    float ndcZ=z*2.-1.;
    return -(gbufferProjectionInverse[2].z*ndcZ+gbufferProjectionInverse[3].z)
         /  (gbufferProjectionInverse[2].w*ndcZ+gbufferProjectionInverse[3].w);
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
    vec3 n0=octDecode(textureLod(colortex1,uv,0.).xy);
    vec2 texel=1./vec2(textureSize(colortex12,0));
    float depthScale=1./max(.06,.05*z0);

    vec4 sum=center;
    float weightSum=1.;
    // 3x3 edge-preserving bilateral filter with stride 2 (10x10 full-res footprint in 9 taps).
    for(int y=-1;y<=1;y++){
        for(int x=-1;x<=1;x++){
            if(x==0 && y==0) continue;
            vec2 tc=uv+vec2(float(x),float(y))*texel*2.;
            if(any(lessThan(tc,vec2(0.))) || any(greaterThan(tc,vec2(1.)))) continue;
            float z=linearZ(tc);
            float wz=exp(-abs(z-z0)*depthScale);
            vec3 n=octDecode(textureLod(colortex1,tc,0.).xy);
            float wn=pow(max(0.,dot(n,n0)),8.);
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
