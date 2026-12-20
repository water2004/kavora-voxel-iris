#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/sky.glsl"
#include "/lib/weather.glsl"
in vec2 uv;
uniform sampler2D colortex0,colortex1,colortex2,colortex3;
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
    vec3 k=keyDir();
    vec3 tr=id==32?vec3(1.):shadowAt(p,n,KV_SHADOW_TAPS)*cloudShadow(p);
    int source=int(round(meta.w*4095.));
    tr*=float(source>>4)/255.;
    float level=float(source&15)/15.;
    vec3 local=heldLighting(p,n);
    float opening=info.w;
    vec4 gather=(id==32 || id==16 || KV_BOUNCE==0.)?vec4(0.,0.,0.,1.):diffuseGather(p,n,opening);
    vec3 diffuse=directDiffuse(p,n,tr,opening,info.z,gather.rgb)+local*KV_LAMPS;
    diffuse*=gather.a;
    vec3 beam=keyLight()*tr*smoothstep(0.,.64,opening);
    diffuse+=beam*(min(max(dot(ns,k),0.),2.*max(dot(n,k),0.))-max(dot(n,k),0.));
    float backscatter=s.b>.251?(s.b*255.-64.)/191.:0.;
    if(id==2 || id==10) backscatter=max(backscatter,.53);
    diffuse+=beam*max(0.,-dot(n,k))*backscatter;
    float r=max(.045,m.roughness);
    Highlight h=Highlight(ns,v,m.f0,r*r*r*r);
    vec3 sunSpec=beam*max(0.,dot(ns,k))*ggx(h,k,.00035);
    vec3 F=m.f0+(1.-m.f0)*pow(1.-saturate(dot(ns,v)),5.);
    vec3 c=albedo*((1.-m.metallic)*(1.-F)*diffuse*base.a+.0035)+sunSpec;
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
