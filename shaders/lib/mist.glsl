// Integrate only on the eye ray. Surface radiance used by SSR is fog-free.
vec3 cameraMedium(vec3 hdr,vec3 d,float reach,float opening){
    if(isEyeInWater==2) return mix(hdr,vec3(.95,.097,.017),1.-exp(-2.8*reach));
    if(isEyeInWater==3) return mix(hdr,vec3(.51,.64,.82),1.-exp(-.48*reach));
    vec3 k=keyDir();
    if(isEyeInWater==1) {
        float r=min(reach,42.);
        vec3 tr=vec3(0.);
        for(int i=0;i<8;i++){
            vec3 q=d*r*((float(i)+.5)/8.);
            tr+=shadowAt(q,k,1);
        }
        vec3 incident=keyLight()*tr*.125*cloudShadow(vec3(0.));
        return waterPath(hdr,d,r,skyIrradiance(),cellFlux(d*r*.35,0.),incident,k,viewerClimate());
    }
#ifdef KV_NETHER
    float haze=1.-exp(-.014*reach*KV_FOG);
    return mix(hdr,.014+.62*fogColor*fogColor,haze);
#elif defined(KV_END)
    return mix(hdr,vec3(.064,.033,.106),1.-exp(-.002*reach*KV_FOG));
#else
    vec4 c=viewerClimate();
    float dawn=1.-smoothstep(.04,.41,abs(sunDir().y));
    float r=min(124.,reach);
    float sunAngle=max(0.,dot(d,k));
    float forward=.10+.17*sunAngle+.49*pow(sunAngle,9.);
    float skyAccess=mix(saturate(float(eyeBrightnessSmooth.y)/240.),opening,.4);
    vec3 scatter=vec3(0.);
    vec3 beam=keyLight()*cloudShadow(d*r*.46)*forward*KV_SHAFTS;
    vec3 ambient=skyIrradiance()*.56*hazeTint(c)*skyAccess;
    float T=1.;
    float grain=hash12(gl_FragCoord.xy);
    float span=r/float(KV_FOG_STEPS);
    float base=.0012+.0035*rainStrength+.0037*dawn+.0012*c.x;
    for(int i=0;i<KV_FOG_STEPS;i++){
        vec3 q=d*((float(i)+grain)*span);
        float h=cameraPosition.y+q.y;
        float bank=airNoise((q.xz+cameraPosition.xz-windOffset()*.11)*.026);
        float ground=exp(-.036*max(h-64.,0.))*(.3+1.37*bank);
        float tau=KV_FOG*span*(.00025+base*ground);
        float stepT=exp(-tau);
        vec3 source=ambient+beam*shadowAt(q,k,1)+cellFlux(q,0.)*.54*KV_LAMPS;
        scatter+=T*source*(1.-stepT);
        T*=stepT;
    }
    float air=hazeDensity(c,rainStrength)*max(0.,reach-.8*r);
    vec3 haze=skyAir(d,sunDir(),rainStrength)*hazeTint(c)*skyAccess;
    return scatter+T*mix(hdr,haze,1.-exp(-air));
#endif
}
