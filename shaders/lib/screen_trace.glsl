#ifndef KV_SCREEN_TRACE
#define KV_SCREEN_TRACE
#include "/lib/view.glsl"

// Short-range screen-space contact shadow along a light ray using depthtex1.
// Catches sub-voxel geometry (grass blades, flowers, fences, modded shapes)
// uniformly for all local and handheld lights without per-block special cases.
float screenContactShadow(vec3 worldP,vec3 n,vec3 dir,float maxDist) {
#if defined(KV_DIMENSIONS) && defined(KV_CONTACT_SHADOW)
    float camDist=length(worldP);
    float fade=1.-smoothstep(18.,28.,camDist);
    if(fade<=0. || maxDist<=.06) return 1.;

    vec3 vPos=(gbufferModelView*vec4(worldP,1.)).xyz;
    vec3 vDir=mat3(gbufferModelView)*dir;
    vec3 vNorm=mat3(gbufferModelView)*n;
    // worldP already includes lighting.glsl's +0.026*n offset; keep extra bias minimal
    // so shadows stay firmly grounded at the base of grass blades and blocks.
    vec3 origin=vPos+vNorm*(.004+.001*camDist);

    const int STEPS=10;
    float j=hash12(gl_FragCoord.xy+float(frameCounter&63)*vec2(17.13,31.71));
    vec2 cj=currentJitter();
    float pz=gbufferProjectionInverse[2].z, p3z=gbufferProjectionInverse[3].z;
    float pw=gbufferProjectionInverse[2].w, p3w=gbufferProjectionInverse[3].w;

    for(int i=0;i<STEPS;i++){
        float t=(float(i)+.25+.75*j)/float(STEPS);
        float dist=mix(t,t*t,.45)*maxDist;
        vec3 sampleView=origin+vDir*dist;
        if(sampleView.z>=-.05) break;
        vec4 clip=gbufferProjection*vec4(sampleView,1.);
        vec2 tc=clip.xy/max(clip.w,1e-5)*.5+.5+cj;
        if(any(lessThan(tc,vec2(0.))) || any(greaterThan(tc,vec2(1.)))) break;
        float z=textureLod(depthtex1,tc,0.).r;
        if(z>=1. || z<.56) continue;
        float ndcZ=z*2.-1.;
        float hitZ=(pz*ndcZ+p3z)/(pw*ndcZ+p3w);
        float diff=hitZ-sampleView.z;
        float thickness=.09+.06*dist+.01*camDist;
        if(diff>.006 && diff<thickness){
            float edge=1.-smoothstep(.7,1.,t);
            return 1.-fade*edge;
        }
    }
#endif
    return 1.;
}
#endif
