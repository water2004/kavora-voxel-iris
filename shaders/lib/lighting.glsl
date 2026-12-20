#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/light/daylight.glsl"
#include "/lib/light/emitters.glsl"

vec3 irradianceAt(ivec3 local,vec3 n,float open) {
    vec3 coarse = skyIrradiance()*(.59+.33*n.y)*open*open;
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
    return mix(coarse,value,fine*KV_BOUNCE);
}

// E+ - E- equals four times the first moment of the incoming radiance.
// The mean of the six lobes estimates its zeroth moment. Convolve those
// moments with the phase function, excluding the separate directional beam.
vec3 probeScatter(int index,vec3 ray,float g) {
    int id = 3*index;
    vec3 mean = vec3(0.), first = vec3(0.);
    for (int axis=0;axis<3;axis++) {
        uvec2 pair = lobes[id+axis];
        vec3 a = energy(pair.x), b = energy(pair.y);
        mean += a+b;
        first += (a-b)*ray[axis];
    }
    return max(vec3(0.),mean/6.+.75*g*first);
}
// Integrate the volume on continuous world-space coordinates. The probe
// stores the mean plus its first angular moment in the two spare bytes.
vec3 cellFlux(vec3 p,float vanilla){
    vec3 local=cellSpace(p)-.5;
    ivec3 base=ivec3(floor(local));
    vec3 f=fract(local);
    vec3 sum=vec3(0.);
    for(int i=0;i<8;i++){
        ivec3 stepCell=ivec3(i&1,(i>>1)&1,i>>2);
        vec3 w=mix(1.-f,f,vec3(stepCell));
        sum+=w.x*w.y*w.z*energy(lampAt(base+stepCell).y);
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
vec3 heldLighting(vec3 p,vec3 n) {
    vec3 light=vec3(0.);
    for(int i=0;i<2;i++) {
        float power=float(i==0?heldBlockLightValue:heldBlockLightValue2)/15.;
        if(power<=0.) continue;
        vec3 delta=mat3(gbufferModelViewInverse)*vec3(i==0?.32:-.32,-.24,-.46)-p;
        float r=length(delta);
        float gain=lampIntensity(power,r*r)*max(0.,dot(n,delta)/max(.001,r));
        if(gain<=0.) continue;
        vec3 hit,face;
        uint data;
        if(traceWorld(p+.035*n,delta/max(r,.001),r-.12,hit,face,data)) continue;
        light+=lampTint(i==0?heldItemId:heldItemId2)*gain;
    }
    return light;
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
vec3 directDiffuse(vec3 p,vec3 n,vec3 tr,float skyLight,float blockLight,Highlight h,
                   vec3 albedo,bool secondary,out vec3 specular) {
    vec3 q=cellSpace(p)+n*.026;
    ivec3 receiver=ivec3(floor(q));
    vec3 gap=min(q,vec3(extent)-q);
    float trust=smoothstep(0.,8.,min(gap.x,min(gap.y,gap.z)));
    float open=skyLight;
#ifndef KV_OVERWORLD
    open=1.;
#endif
    vec3 incoming=skyIrradiance()*(.59+.33*n.y)*open*open;
    vec3 vanilla=vec3(1.,.6,.27)*pow(blockLight,3.)*.86;
    vec3 local=vanilla;
    specular=vec3(0.);
    if(trust>0.){
        float ao;
        vec3 bounce;
        vec3 distant=sampleLight(cellSpace(p)+n*.499,n,open,bounce,ao).rgb;
        incoming=mix(incoming,bounce*ao,trust);
        vec3 direct=localRadiance(q,n,distant,h,albedo,.01+peak(incoming*albedo),secondary,specular);
        local=mix(vanilla,direct,trust);
        specular*=trust*KV_LAMPS;
    }
    return incoming+keyLight()*tr*(max(0.,dot(n,keyDir()))*smoothstep(.0,.64,skyLight))+local*KV_LAMPS;
}
// A secondary hit and a GI probe see the same incident field as the primary
// surface. The captured voxel only carries a coarse diffuse reflectance.
vec3 voxelRadiance(vec3 p,vec3 n,uint data,float opening){
    int id=cellId(data);
    vec3 a=cellColor(data);
    a*=a;
    if(id==15) return molten(a);
    vec3 at=p+.055*n;
    vec3 tr=shadowAt(at,n,1);
    vec3 specular;
    vec3 light=directDiffuse(at,n,tr,opening,0.,diffuseOnly(),a,true,specular);
    float level=cellGlow(data);
    return a*light+KV_EMISSION*lampTint(id)*level*level*(.04+3.4*a);
}

#endif
