#ifndef KV_LIGHTING
#define KV_LIGHTING
#include "/lib/cell.glsl"
#include "/lib/finish.glsl"
#include "/lib/sky_air.glsl"
#include "/lib/climate.glsl"
uniform sampler3D voxelLight;
uniform usampler3D voxelScene;
uniform sampler2D shadowtex0,shadowtex1,shadowcolor0;
uniform mat4 shadowModelView,shadowProjection;
uniform int heldBlockLightValue,heldBlockLightValue2,heldItemId,heldItemId2;
vec3 keyLight(){
#ifdef KV_OVERWORLD
    return airLight(dot(sunDir(),keyDir())>0.?0:1)/AIR_PI;
#elif defined(KV_END)
    return vec3(.23,.21,.39);
#else
    return vec3(.0);
#endif
}
vec3 skyIrradiance() {
#ifdef KV_OVERWORLD
    return max(airLight(6),vec3(.005,.009,.018))*KV_SKY*skyReturn(viewerClimate());
#elif defined(KV_NETHER)
    return .025+fogColor*fogColor*.56;
#else
    return vec3(.085,.072,.146);
#endif
}
vec3 shadowAt(vec3 p,vec3 n,int taps) {
#ifndef KV_OVERWORLD
    return vec3(1.);
#else
    vec3 q=(shadowProjection*shadowModelView*vec4(p+n*.028,1.)).xyz;
    float stretch=.16+.84*length(q.xy);
    q.xy/=stretch;
    q.z*=.35;
    float fade=smoothstep(.89,.995,max(abs(q.x),abs(q.y)));
    if(fade>=1. || abs(q.z)>=1.) return vec3(1.);
    q=q*.5+.5;
    q.z-=.000055+.000165*stretch;
    vec3 tr=vec3(0.);
    vec3 world=p+mod(cameraPosition,256.);
    float angle=hash12(floor(world.xz*32.)+floor(world.y*31.)) * 6.28318;
    float texel=1./float(textureSize(shadowtex1,0).x);
    float blocker=textureLod(shadowtex1,q.xy,0.).r;
    float radius=texel*(1.15+clamp((q.z-blocker)*120.,0.,3.));
    for(int i=0;i<taps;i++){
        float phi=angle+float(i)*2.399963;
        vec2 tc=q.xy+vec2(cos(phi),sin(phi))*sqrt(float(i)/float(taps))*radius;
        float a=textureLod(shadowtex0,tc,0.).r;
        if(q.z<=a) tr+=1.;
        else if(q.z<=textureLod(shadowtex1,tc,0.).r) tr+=textureLod(shadowcolor0,tc,0.).rgb;
    }
    return mix(tr/float(taps),vec3(1.),fade);
#endif
}
vec3 cellFlux(vec3 p,float vanilla) {
    ivec3 size=textureSize(voxelLight,0);
    vec3 q=cellSpace(p,size);
    vec3 outside=vec3(1.,.6,.27)*pow(vanilla,3.)*.86;
    vec3 gap=min(q,vec3(size)-q);
    float coverage=smoothstep(0.,5.,min(gap.x,min(gap.y,gap.z)));
    if(coverage<=0.) return outside;
    vec3 field=textureLod(voxelLight,q/vec3(size),0.).rgb;
    return mix(outside,field+outside*(.16+.5*(1.-smoothstep(.003,.06,peak(field)))),coverage);
}
// Traverse recorded optical cells. A query may leave the captured scene
// without finding a surface. The caller owns the sky fallback.
bool traceWorld(vec3 p,vec3 d,float reach,out vec3 hit,out vec3 normal,out uint data){
    ivec3 size=textureSize(voxelScene,0);
    vec3 o=cellSpace(p,size);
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
        data=texelFetch(voxelScene,cell,0).r;
        int id=cellId(data);
        if(data==0u || id==14 || id==4 || id==5 || id==10) continue;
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
vec3 directDiffuse(vec3 p,vec3 n,vec3 tr,float skyLight,float lamp,vec3 bounce) {
    vec3 sky=skyIrradiance()*(.59+.33*n.y);
#ifdef KV_OVERWORLD
    sky*=skyLight*skyLight;
#endif
    vec3 local=cellFlux(p+.48*n,lamp);
    return sky+keyLight()*tr*(max(0.,dot(n,keyDir()))*smoothstep(.0,.64,skyLight))+
           local*KV_LAMPS+bounce*KV_BOUNCE;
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
    vec3 light=directDiffuse(at,n,tr,opening,0.,vec3(0.));
    float level=cellGlow(data);
    return a*light+KV_EMISSION*lampTint(id)*level*level*(.04+3.4*a);
}
vec4 diffuseGather(vec3 p,vec3 n,float opening){
    vec3 extent=vec3(textureSize(voxelScene,0))*.5-abs(p);
    float blend=smoothstep(0.,7.,min(extent.x,min(extent.y,extent.z)));
    if(blend<=0.) return vec4(0.,0.,0.,1.);
    vec3 tangent=normalize(cross(n,abs(n.y)>.86?vec3(0.,0.,1.):vec3(0.,1.,0.)));
    vec3 binormal=cross(n,tangent);
    vec3 h,face;
    uint data;
    float occlusion=0.;
    vec3 sum=vec3(0.);
    // Fixed cosine quadrature in face space. No rotating grain or temporal
    // convergence is required to get the first bounce after a block edit.
    for(int i=0;i<4;i++) {
        vec3 d=n*.62+tangent*((i&1)==0?.555:-.555)+binormal*((i&2)==0?.555:-.555);
        if(!traceWorld(p+.04*n,d,6.,h,face,data)) continue;
        float r=length(h-p);
        float weight=1.-smoothstep(1.,6.,r);
        sum+=voxelRadiance(h,face,data,opening)*weight;
        occlusion+=1.-smoothstep(.0,2.6,r);
    }
    return vec4(.15*blend*sum,1.-occlusion*.176*blend);
}
#endif
