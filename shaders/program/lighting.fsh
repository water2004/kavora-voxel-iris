#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/sky.glsl"
#include "/lib/weather.glsl"
in vec2 uv;
uniform sampler2D colortex0,colortex1,colortex2,colortex3,colortex5;
/* RENDERTARGETS: 6 */
layout(location=0) out vec4 lit;
void main() {
    vec3 p;
    if(!surfaceAt(uv,false,p)){
        lit=vec4(skyRadiance(worldRay(uv)),0.);
        return;
    }
    vec4 base=textureLod(colortex0,uv,0.);
    vec4 info=textureLod(colortex1,uv,0.);
    vec4 meta=textureLod(colortex3,uv,0.);
    vec3 n=octDecode(meta.xy),v=normalize(-p);
    vec3 ns=visibleNormal(n,octDecode(info.xy),v);
    int id=int(round(meta.z*255.));
    vec3 albedo=base.rgb*base.rgb;
    vec4 s=textureLod(colortex2,uv,0.);
    float waterFilm;
    DryMaterial m=finishAt(id,albedo,s,n,info.w,waterFilm);
    int source=int(round(meta.w*4095.));
    float level=float(source&15)/15.;
    float opening=info.w;
#ifdef KV_END
    opening=1.;
#endif
    float r=max(.045,m.roughness);
    Highlight h=Highlight(ns,v,m.f0,r*r*r*r);
    vec3 lampSpec;
    vec3 diffuse=diffuseField(p,n,opening,info.z,h,albedo,false,lampSpec);
    vec3 front;
    float depth=0.;
#ifdef KV_OVERWORLD
    if(id!=32){
        if(isEyeInWater==1 && round(texelFetch(colortex5,ivec2(gl_FragCoord.xy),0).z*255.)!=14.) depth=max(.05,-p.y);
        else if(isEyeInWater!=1 && round(texelFetch(colortex5,ivec2(gl_FragCoord.xy),0).z*255.)==14. && surfaceAt(uv,true,front))
            depth=max(0.,front.y-p.y);
    }
#endif
    vec3 sunSpec,tr;
    float scatter=s.b>.251?(s.b*255.-64.)/191.:0.;
    diffuse+=incidentLight(p,n,id,opening,float(source>>4)/255.,scatter,depth,h,false,sunSpec,tr);
    vec3 F=m.f0+(1.-m.f0)*pow(1.-saturate(dot(ns,v)),5.);
    vec3 c=albedo*((1.-m.metallic)*(1.-F)*diffuse*base.a+.0035)+sunSpec+lampSpec;
    c+=F*(skyIrradiance()*opening*.49+cellFlux(p+.48*n,info.z))*(.34+.66*r);
    float glow=s.a<.999?s.a*(255./254.):0.;
    c+=KV_EMISSION*(5.*glow*albedo+lampTint(id)*level*level*(.04+3.4*albedo));
    if(id==15) c=molten(albedo);
#if KV_DEBUG == 1
    c=albedo;
#elif KV_DEBUG == 2
    c=.5+.5*ns;
#elif KV_DEBUG == 3
    c=tr;
#elif KV_DEBUG == 4
    c=cellFlux(p+.48*n,0.);
#elif KV_DEBUG == 5
    c=vec3(info.zw,level);
#elif KV_DEBUG == 6
    c=s.rgb;
#elif KV_DEBUG == 7
    c=vec3(.03,.12,.35);
#ifdef VOXY
    if(textureLod(depthtex1,uv,0.).r>=1.) c=vec3(.03,.87,.25);
#endif
#endif
    lit=vec4(c,r);
}
