#include "/lib/medium.glsl"
uniform sampler2D environmentTex;
vec3 reflectedSky(vec3 d){
#if defined(KV_CLOUDS) && defined(KV_OVERWORLD)
    vec2 res=textureSize(environmentTex,0);
    float u=atan(d.z,d.x+1e-7)*.159154943+.5;
    float h=asin(clamp(d.y,0.,1.))*.63661977;
    float v=(sqrt(.16+2.4*h)-.4)/1.2;
    vec4 sampleSky=textureLod(environmentTex,vec2((1.+u*(res.x-2.))/res.x,v),0.);
    vec3 discs=airLight(0)*smoothstep(.99968,.99986,dot(d,sunDir()))*5.
              +airLight(1)*smoothstep(.99941,.99971,-dot(d,sunDir()))*4.;
    return sampleSky.rgb+sampleSky.a*discs;
#elif defined(KV_END)
    float u=atan(d.z,d.x+1e-7)*.159154943+.5;
    return textureLod(environmentTex,vec2((1.+u*510.)/512.,.5+asin(clamp(d.y,-1.,1.))*.318309886),0.).rgb;
#else
    return skyRadiance(d);
#endif
}
#include "/lib/waves.glsl"
// The only input to secondary rays is opaque, unattenuated radiance.
// Validate depth against a ray segment rather than sampling a displaced UV.
float screenRay(vec3 p,vec3 d,float reach,out vec2 tc,out float distanceHit){
    float t=.045;
    float stepLength=max(.078,length(p)*1.9/viewHeight);
    for(int i=0;i<KV_SSR_STEPS;i++){
        float a=t;
        t=min(t+stepLength,reach);
        vec3 x=p+d*t;
        vec3 screen=toScreen(x);
        if(screen.z<=0. || any(greaterThanEqual(abs(screen.xy-.5),vec2(.5)))) break;
        vec3 h;
        if(surfaceAt(screen.xy,false,h) && dot(x-h,x)>0.){
            float miss=length(x)-length(h);
            if(miss<max(.18,.028*length(x)+stepLength)){
                for(int b=0;b<5;b++){
                    float middle=.5*(a+t);
                    vec3 r=p+middle*d, q=toScreen(r), y;
                    if(surfaceAt(q.xy,false,y) && dot(r-y,r)>0.) t=middle;
                    else a=middle;
                }
                vec3 r=p+d*t;
                tc=toScreen(r).xy;
                if(!surfaceAt(tc,false,h) || length(h-p)<.074) return 0.;
                distanceHit=t;
                float tolerance=.095+.013*length(r);
                vec2 edge=min(tc,1.-tc);
                return smoothstep(.0,.07,min(edge.x,edge.y))*(1.-smoothstep(tolerance,2.*tolerance,length(h-r)));
            }
            // A closer occluder hides the rest of the projected segment.
            break;
        }
        if(t>=reach) break;
        stepLength*=1.+5.6/float(KV_SSR_STEPS);
    }
    return 0.;
}
vec3 sceneRay(vec3 p,vec3 d,float openness,bool through,vec3 continuation,float backDistance,out float travel){
    vec2 tc=vec2(0.);
    float r=0.;
    float trust=screenRay(p,d,through?40.:96.,tc,r);
    vec3 screenHit=textureLod(colortex6,tc,0.).rgb;
    if(trust>.998){ travel=r; return screenHit; }
    vec3 hit,n;
    uint data;
    vec3 other;
    if(traceWorld(p,d,through?36.:54.,hit,n,data)){
        other=voxelRadiance(hit,n,data,openness,through?max(.0,p.y-hit.y):0.);
        travel=length(hit-p);
        if(through && backDistance>0.){
            float sameDepth=1.-smoothstep(.34,2.,abs(travel-backDistance));
            other=mix(other,continuation,.56*sameDepth);
        }
    }else if(through){
        travel=backDistance>0.?backDistance:28.;
        other=continuation;
    }else{
        travel=1e4;
        other=reflectedSky(d)*smoothstep(.0,.86,openness);
    }
    travel=mix(travel,r,trust);
    return mix(other,screenHit,trust);
}

vec3 waterRadiance(vec3 color,vec3 p,vec3 ray,float path,float openness){
    vec3 k=keyDir();
    vec3 local=cellFlux(p,0.);
    vec3 sun=keyLight()*shadowAt(p,k,1)*openness*cloudShadow(p);
    return waterPath(color,ray,path,skyIrradiance()*openness,local,sun,k,viewerClimate());
}
vec3 interfaceRadiance(vec3 hdr,vec3 p,vec3 d,vec3 normal,int id,float openness,vec4 glass,float backDistance,out float parallax){
    bool water=id==14;
    float sigma=.006;
    vec3 n=normal;
    if(water && abs(n.y)>.9) n=waveNormal(p,d,length(p),openness,n,sigma);
    if(dot(d,n)>0.) n=-n;
    float mu=saturate(-dot(n,d));
    bool submerged=water && isEyeInWater==1;
    float eta=water?(submerged?1.333:WATER_ETA):.675;
    vec3 bend=refract(d,n,eta);
    float F=water?waterFresnel(mu):.042+.958*pow(1.-mu,5.);
    if(dot(bend,bend)<.01) F=1.;
    else if(submerged) F=waterFresnel(abs(dot(n,bend)));
    vec3 transmissionColor=hdr;
    float depth=backDistance;
    if(water && !submerged && F<.999){
        vec3 bottom=sceneRay(p-.045*normal,bend,openness,true,hdr,backDistance,depth);
        transmissionColor=waterRadiance(bottom,p,bend,depth,openness);
    }else if(!water){
        float density=id==4?max(.58,glass.a):glass.a;
        transmissionColor*=mix(vec3(1.),glass.rgb*glass.rgb,density);
        transmissionColor+=glass.rgb*glass.rgb*density*(.18*skyIrradiance()*openness+.2*cellFlux(p,0.));
    }
    vec3 reflected=reflect(d,n);
    float travel;
    vec3 incident=sceneRay(p+normal*.052,reflected,openness,false,vec3(0.),0.,travel);
    if(submerged) incident=waterRadiance(incident,p,reflected,min(32.,travel),openness);
    vec3 k=keyDir();
    float a=max(.00036,sigma*sigma);
    float align=1.-clamp(dot(k,reflected),-1.,1.);
    vec3 glitter=keyLight()*shadowAt(p,normal,3)*cloudShadow(p)*smoothstep(.12,.76,openness)
        *exp(-align/(.00045+2.*a))*(.025/(a+.00045));
    bool transmitted=luminance(transmissionColor)*(1.-F)>luminance(incident+glitter)*F;
    float dist=length(p);
    float ratio=dist/max(.001,dist+(transmitted?depth:travel));
    parallax=(transmitted ? 1. : 0.)+.99*ratio;
    return mix(transmissionColor,incident+glitter,F);
}
vec3 gloss(vec3 hdr,vec3 p,vec3 d,float r,vec4 face){
    vec4 surface=textureLod(colortex1,uv,0.);
    vec3 n=octDecode(face.xy);
    vec3 ns=visibleNormal(n,octDecode(surface.xy),-d);
    vec3 a=textureLod(colortex0,uv,0.).rgb;
    a*=a;
    float wet;
    DryMaterial mat=finishAt(int(round(face.z*255.)),a,textureLod(colortex2,uv,0.),n,surface.w,wet);
    if(wet>.001 && n.y>.9){
        vec2 slope=rainPatch(eye+p,2.*length(p)/viewHeight,false)[2].xz;
        ns=normalize(mix(ns,n,.7*wet)-vec3(slope.x,0.,slope.y)*wet);
    }
    vec3 reflected=reflect(d,ns);
    if(dot(n,reflected)<0.) reflected=reflect(d,n);
    float travel;
    vec3 radiance=sceneRay(p+n*.049,reflected,surface.w,false,vec3(0.),0.,travel);
    vec3 f=filmFresnel(mat,wet);
    vec3 F=f+(1.-f)*pow(1.-saturate(-dot(ns,d)),5.);
    return hdr+F*radiance*(1.-smoothstep(.14,.48,r));
}
