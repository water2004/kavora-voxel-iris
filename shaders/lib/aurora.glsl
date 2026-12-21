#ifndef KV_AURORA_GLSL
#define KV_AURORA_GLSL
#include "/lib/view.glsl"
#include "/lib/climate.glsl"
uniform int worldDay;

float auroraNoise(vec2 p) {
    vec2 i=floor(p), f=fract(p);
    f=f*f*(3.-2.*f);
    float a=hash12(i);
    float b=hash12(i+vec2(1.,0.));
    float c=hash12(i+vec2(0.,1.));
    float d=hash12(i+vec2(1.,1.));
    return mix(mix(a,b,f.x),mix(c,d,f.x),f.y);
}

float auroraTri(float x) {
    return abs(fract(x)-.5);
}

float auroraCurtain(vec2 p,float t,float seed) {
    float angle=seed*6.2831853;
    float ca=cos(angle), sa=sin(angle);
    vec2 q=mat2(ca,-sa,sa,ca)*p;

    // Gentle large-scale domain warp for meandering magnetic ribbons.
    float w1=auroraNoise(q*.32+vec2(t*.018,-t*.012)+seed*19.3);
    float w2=auroraNoise(q*.65-vec2(t*.014,t*.021)+seed*7.1);
    float warp=w1*1.15+w2*.55;

    // Two folded curtain ribbons with distinct phases.
    float r1=smoothstep(.16,0.,auroraTri(q.y*.38+sin(q.x*.28+t*.035)*.6+warp*.95));
    float r2=smoothstep(.14,0.,auroraTri(q.y*.58-cos(q.x*.42-t*.028)*.5-warp*.72+.37))*.68;
    float band=max(r1,r2);
    if(band<=.001) return 0.;

    // Fine vertical ray striations drifting along the curtain.
    float rays=auroraNoise(vec2(q.x*3.6+warp*2.1,q.y*.85-t*.055));
    float detail=.45+.55*smoothstep(.22,.82,rays);

    // Broad patch modulation so auroras form natural arcs rather than a uniform dome.
    float patchMask=smoothstep(.22,.72,auroraNoise(q*.18+vec2(-t*.006,seed*11.7)));
    return band*detail*patchMask;
}

vec3 auroraRadiance(vec3 d) {
#if KV_AURORA_MODE == 0
    return vec3(0.);
#else
    if(KV_AURORA<=0. || d.y<=.015) return vec3(0.);
    float night=(1.-smoothstep(-.20,-.04,sunDir().y))*(1.-rainStrength)*(1.-rainStrength);
    if(night<=.001) return vec3(0.);

    float daySeed=hash12(vec2(float(worldDay)+.37,float(KV_CLOUD_SEED)*.0013+7.1));
    float frost=viewerClimate().z;
#if KV_AURORA_MODE == 1
    // Random clear nights (~42% globally, ~78% in cold/snowy biomes).
    float threshold=mix(.58,.22,frost);
    float presence=smoothstep(threshold,threshold+.18,daySeed)*(.7+.5*fract(daySeed*13.7));
#elif KV_AURORA_MODE == 2
    float presence=frost*(.75+.35*daySeed);
#else
    float presence=1.;
#endif
    if(presence<=.001) return vec3(0.);

    float t=frameTimeCounter*max(.2,KV_WIND);
    float hueShift=fract(daySeed*29.3);
    float jitter=hash12(d.xz*2048.+float(frameCounter&63)*vec2(17.13,31.71));

    // Integrate 12 vertical altitude slices to form true 3D hanging curtains.
    const int LAYERS=12;
    vec3 sum=vec3(0.);
    vec3 lowCol=vec3(.07,.95,.50);
    vec3 highCol=mix(vec3(.20,.30,.96),vec3(.74,.16,.60),hueShift);
    vec3 rimCol=vec3(.65,.12,.46);

    for(int i=0;i<LAYERS;i++){
        float u=(float(i)+jitter)/float(LAYERS);
        float h=mix(1.,2.55,u);
        vec2 p=d.xz/(d.y+.15)*h;
        float density=auroraCurtain(p,t,daySeed);
        if(density<=.001) continue;
        // Sharp luminous bottom edge, soft exponential upper tail.
        float profile=smoothstep(0.,.16,u)*exp(-2.25*u);
        vec3 col=mix(lowCol,highCol,smoothstep(.20,.82,u));
        col+=rimCol*smoothstep(.15,0.,u)*.28;
        sum+=col*(density*profile);
    }

    float horizon=smoothstep(.015,.22,d.y);
    return sum*(.32*KV_AURORA*night*presence*horizon/float(LAYERS));
#endif
}
#endif
