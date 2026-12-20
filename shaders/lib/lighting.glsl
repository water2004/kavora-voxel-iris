#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/light/mobile.glsl"
#include "/lib/light/emitters.glsl"
#include "/lib/weather.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/caustic_sample.glsl"

vec3 irradianceAt(ivec3 local,vec3 n,float open) {
    vec3 coarse = ambientSky(n,open);
    ivec3 q = local-gridBase();
    float fine = inGrid(q) ? gridCoverage(q) : 0.;
    if (fine<1.) coarse+=KV_LAMPS*outerIrradiance(local,2.*n);
    if (fine<=0.) return coarse;
    int id = 3*gridIndex(q);
    vec3 value = vec3(0.);
    for (int axis=0;axis<3;axis++) {
        if (abs(n[axis])<.001) continue;
        uvec2 pair = lobes[id+axis];
        value += n[axis]*n[axis]*energy(n[axis]>0. ? pair.x : pair.y);
    }
    return mix(coarse,value*KV_BOUNCE,fine);
}

vec3 cellFlux(vec3 p,float vanilla){
    vec3 local=cellSpace(p)-.5;
    ivec3 base=ivec3(floor(local));
    vec3 f=fract(local);
    vec3 sum=vec3(0.);
    for(int i=0;i<8;i++){
        ivec3 stepCell=ivec3(i&1,(i>>1)&1,i>>2);
        vec3 w=mix(1.-f,f,vec3(stepCell));
        sum+=w.x*w.y*w.z*lampEstimate(base+stepCell);
    }
    vec3 border=min(local,vec3(extent)-local);
    float trust=smoothstep(0.,8.,min(border.x,min(border.y,border.z)));
    return mix(vec3(1.,.6,.27)*pow(vanilla,3.)*.86,sum,trust);
}
// Traverse recorded optical cells. A query may leave the captured scene
// without finding a surface. The caller owns the sky fallback.
bool traceWorld(vec3 p,vec3 d,float reach,out vec3 hit,out vec3 normal,out uint data){
    ivec3 size=textureSize(voxelScene,0);
    vec3 o=cellSpace(p);
    ivec3 cell=ivec3(floor(o));
    ivec3 stepDir=ivec3(sign(d));
    vec3 inv=1./max(abs(d),vec3(1e-6));
    vec3 side=mix(fract(o),1.-fract(o),greaterThanEqual(d,vec3(0.)))*inv;
    for(int j=0;j<int(ceil(1.74*reach))+3;j++){
        int axis=side.x<min(side.y,side.z)?0:side.y<side.z?1:2;
        float distance=side[axis];
        if(distance>=reach) break;
        side[axis]+=inv[axis];
        cell[axis]+=stepDir[axis];
        if(!resident(cell,size)) break;
        uvec2 record=worldLoad(cell);
        data=record.x;
        int id=cellId(data);
        if(data==0u || id==14 || id==4 || id==5 || id==10) continue;
        if(worldKind(record)==KV_PARTIAL){
            vec3 n;
            if(!shapeHit(record,o-vec3(cell),mix(-inv,inv,greaterThanEqual(d,vec3(0.))),
                         distance,min(side.x,min(side.y,side.z)),n)) continue;
        }
        hit=p+d*distance;
        normal=vec3(0.);
        normal[axis]=-float(stepDir[axis]);
        return true;
    }
    return false;
}

// Resolve irradiance on the receiving side of the surface. Cells touching
// the receiver have a finite footprint. Missing solid-angle support at a
// corner contributes local occlusion independently of the normalized light.
vec4 sampleLight(vec3 p, vec3 n, float open, out vec3 bounce, out float ao) {
    bounce = vec3(0.);
    vec3 f = fract(p-.5);
    ivec3 base = ivec3(floor(p-.5));
    vec4 light = vec4(0.);
    float sum = 0.;
    for (int i=0;i<8;i++) {
        ivec3 delta = (ivec3(i)>>ivec3(0,1,2))&1;
        vec3 w = mix(1.-f,f,vec3(delta));
        float k = w.x*w.y*w.z;
        if (k<.0005) continue;
        uvec2 c = worldLoad(base+delta);
        if (worldKind(c)==2u || worldKind(c)==0u) continue;
        vec3 farLight = cosineResponse(distantCells[lampIndex(base+delta)],n);
        light += vec4(farLight,open)*k;
        sum += k;
        bounce += irradianceAt(base+delta,n,open)*k;
    }
    ao = .35+.65*sqrt(min(1.,sum));
    bounce /= max(.001,sum);
    return light/max(.001,sum);
}

// Receiver position, hit BRDF and normal are shared by primary and
// secondary queries. Only the visibility budget differs for reflections.
vec3 incidentLight(vec3 p,vec3 n,int id,float open,float relief,float scatter,
                   float depth,Highlight h,bool secondary,out vec3 specular,out vec3 tr) {
    vec3 air=keyDir();
    bool leaves=id==2 || id==10;
    bool submerged=depth>0.;
    vec3 face=leaves && dot(n,air)<0. ? -n : n;
    float cosine=dot(n,air);
    vec3 direct=vec3(0.);
    tr=vec3(0.);
    specular=vec3(0.);
    if(submerged) {
        vec3 bent=refractedSun(air);
        vec3 sigma=waterAttenuation(viewerClimate());
        float path=depth/bent.y;
        vec3 entry=p+bent*path;
        tr=shadowAt(entry,air,1)*cloudShadow(entry)*waterBeamThrough(air,bent,path,sigma);
        vec3 q=cellSpace(p)+.025*n;
        if(worldContains(ivec3(floor(q)))){
            float traced;
            vec3 detail=waterSunlight(q,air,bent,sigma,traced);
            if(traced>0.){
                float trust=1.-smoothstep(37.,53.,length(p.xz));
                tr=mix(tr,detail,trust);
                path=mix(path,traced,trust);
            }
        }
        float footprint=2.*length(gbufferProjectionInverse[1].xyz)*length(p)/viewHeight;
        tr*=mix(1.,causticGain(q,air,bent,path),1.-smoothstep(.08,.35,footprint));
        cosine=dot(n,bent);
    } else if(open>0. && (cosine>0. || leaves)) {
        tr=id==32 ? vec3(1.) : shadowAt(p,face,secondary?1:KV_SHADOW_TAPS)*cloudShadow(p);
        tr*=relief*smoothstep(0.,.64,open);
        if(h.alpha2>0.){
            float shading=max(0.,dot(h.normal,air));
            if(!leaves) cosine=min(shading,cosine*2.);
#ifdef KV_END
            const float radius2=.096;
#else
            const float radius2=SUN_RADIUS*SUN_RADIUS;
#endif
            specular=keyLight()*tr*shading*ggx(h,air,radius2);
        }
    }
    float response=leaves ? (.23+.63*abs(cosine))*(cosine<0. ? KV_LEAF_LIGHT : 1.) : max(0.,cosine);
    direct=keyLight()*tr*response;
    if(!submerged && scatter>0. && h.alpha2>0. && dot(h.normal,air)<0.){
        vec3 exitPoint=p-n*(leaves ? .04 : 1.025);
        vec3 visibility=shadowAt(exitPoint,-n,1)*cloudShadow(exitPoint);
        float forward=pow(saturate(dot(air,-h.view)),4.);
        direct+=keyLight()*visibility*scatter*max(0.,-dot(h.normal,air))*(.36+.52*forward);
    }
    return direct;
}

vec3 diffuseField(vec3 p,vec3 n,float skyLight,float blockLight,Highlight h,
                   vec3 albedo,bool secondary,out vec3 specular) {
    vec3 q=cellSpace(p)+n*.026;
    ivec3 receiver=ivec3(floor(q));
    vec3 gap=min(q,vec3(extent)-q);
    float trust=smoothstep(0.,8.,min(gap.x,min(gap.y,gap.z)));
    float open=skyLight;
#ifndef KV_OVERWORLD
    open=1.;
#endif
    vec3 incoming=ambientSky(n,open);
    vec3 vanilla=vec3(1.,.6,.27)*pow(blockLight,3.)*.86;
    vec3 local=vanilla;
    specular=vec3(0.);
    if(trust>0.){
        float ao;
        vec3 bounce;
        vec3 distant=sampleLight(cellSpace(p)+n*.499,n,open,bounce,ao).rgb;
        incoming=mix(incoming,bounce*ao,trust);
        vec3 direct=localRadiance(q,n,distant,h,albedo,.01+peak(incoming*albedo),secondary,specular);
        vec3 unused=vec3(0.);
        if (!secondary) direct+=movingLight(q,n,false,h,specular,unused);
        else if (hasMovingLights) {
            ivec3 cell=receiver-gridBase();
            if(inGrid(cell)) direct+=max(vec3(0.),lampIrradiance(receiver,n)-cosineResponse(lampAt(receiver),n));
        }
        local=mix(vanilla,direct,trust);
        specular*=trust*KV_LAMPS;
    }
    return incoming+local*KV_LAMPS;
}
// A secondary hit and a GI probe see the same incident field as the primary
// surface. The captured voxel only carries a coarse diffuse reflectance.
vec3 voxelRadiance(vec3 p,vec3 n,uint data,float opening,float depth){
    int id=cellId(data);
    vec3 a=cellColor(data);
    a*=a;
    if(id==15) return molten(a);
    vec3 at=p+.055*n;
    vec3 specular,tr;
    vec3 light=diffuseField(at,n,opening,0.,diffuseOnly(),a,true,specular);
    light+=incidentLight(at,n,id,opening,1.,0.,depth,diffuseOnly(),true,specular,tr);
    float level=cellGlow(data);
    return a*light+KV_EMISSION*lampTint(id)*level*level*(.04+3.4*a);
}

#endif
