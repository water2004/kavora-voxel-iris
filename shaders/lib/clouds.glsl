#include "/lib/weather.glsl"
// Return in-scattered light and remaining transmittance, in scene units.
// Rays start at a world position, including for the off-screen water path.
vec4 cloudRay(vec3 origin,vec3 d,float limit,int steps){
    vec4 result=vec4(0.,0.,0.,1.);
#ifdef KV_CLOUDS
#ifdef KV_OVERWORLD
    vec3 k=keyDir();
    float mu=dot(k,d);
    vec3 sky=airLight(6);
    vec2 drift=windOffset();
    origin.xz-=drift;
    float invY=1./(abs(d.y)<.00001?.00001:d.y);
    vec2 ends=(vec2(106.,3168.)-origin.y)*invY;
    float a=max(0.,min(ends.x,ends.y));
    float b=min(min(limit,15600.),max(ends.x,ends.y));
    if(a<b) {
        // Quadratic spacing resolves low cloud bases from the ground.
        float curve=mix(.21,.68,1.-smoothstep(185.,590.,origin.y));
        float start=a;
        float phaseShift=hash12(floor(gl_FragCoord.xy));
#ifdef KV_TAA
        phaseShift=fract(phaseShift+float(frameCounter&15)*.61803399);
#endif
        float phase=.48+.27*pow(max(0.,mu),3.)+.12/pow(max(.073,1.46-1.37*mu),1.35);
        vec3 skyColor=skyAir(d,sunDir(),rainStrength);
        for(int i=0;i<steps;i++){
            float u=float(i+1)/float(steps);
            float endT=mix(a,b,mix(u,u*u,curve));
            float t=mix(start,endT,.1+.8*phaseShift);
            float ds=endT-start;
            start=endT;
            vec3 p=origin+d*t;
            float water=condensation(p);
            if(water<.0002) continue;
            float tau=min(15.,ds*(.094+.047*wetness)*water);
            float sunDepth=.105*sunColumn(p,k);
            float upper=saturate((p.y-170.)/1200.);
            vec3 beam=mix(airLight(7),airLight(8),upper);
            // Narrow forward lobe, broad internal transport, and a sky/ground boundary.
            float direct=phase*exp(-sunDepth);
            float diffuse=.31*exp(-.22*sunDepth)+.105*exp(-.047*sunDepth);
            vec3 light=beam*((direct+diffuse)/AIR_PI);
            light+=sky*(.37+.5*upper+.23*exp(-sunDepth*.27))*vec3(1.,.99,.93);
            light=mix(skyColor,light,exp(-t*(.00013+.00019*wetness)));
            float T=exp(-tau);
            result.rgb+=result.a*(1.-T)*light;
            result.a*=T;
            if(result.a<.008) break;
        }
    }
    // Stretched, optically thin ice above the cumulus layer.
    float t=(4690.-origin.y)*invY;
    if(t>0. && t<min(38000.,limit) && result.a>.008){
        vec2 x=(origin.xz+t*d.xz-drift.yx*.48)*.00043;
        x.y+=.37*x.x+.32*airNoise(x*.7);
        float ice=.48*airNoise(x*vec2(.73,3.))+.32*airNoise(x*vec2(1.4,11.))
            +.2*airNoise(x*vec2(3.3,38.));
        float haze=smoothstep(.5,.83,ice)*(.067+.13*KV_COVER)*(1.-smoothstep(18000.,38000.,t));
        vec3 light=sky*.94+airLight(8)*(.16+.25*pow(max(mu,0.),8.));
        result.rgb+=result.a*haze*light;
        result.a*=1.-haze;
    }
#endif
#endif
    return result;
}
