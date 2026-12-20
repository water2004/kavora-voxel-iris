#include "/lib/dimensions.glsl"
#include "/lib/lighting.glsl"
#include "/lib/galaxy.glsl"
in vec2 uv;
uniform sampler2D colortex0,colortex1,colortex2,colortex3;
/* RENDERTARGETS: 6 */
layout(location=0) out vec4 lit;
vec3 skyRadiance(vec3 d) {
#ifdef KV_OVERWORLD
    vec3 solar=sunDir();
    vec3 c=skyAir(d,solar,rainStrength);
    float cosAngle=dot(d,solar);
    float width=max(.000001,fwidth(cosAngle));
    c+=airLight(0)*smoothstep(.99983-width,.99983+width,cosAngle)*5.;
    c+=airLight(1)*smoothstep(.99956-width,.99956+width,-cosAngle)*4.;
    float amount=stellarVisibility(d);
    if(amount>0.) {
        vec3 g=galacticDirection(d);
        float pixelAngle=2.*length(gbufferProjectionInverse[1].xyz)/viewHeight;
        c+=(milkyWay(g,pixelAngle)+KV_STARS*foregroundStars(g,pixelAngle))*amount;
    }
    return c;
#elif defined(KV_END)
    float t=pow(max(0.,1.-abs(d.y)),4.);
    return vec3(.011,.005,.033)+t*vec3(.11,.048,.17)+foregroundStars(d,2./viewHeight)*.6;
#else
    return fogColor*fogColor*.42;
#endif
}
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
    DryMaterial m=dryMaterial(id,albedo);
    vec4 s=textureLod(colortex2,uv,0.);
    if(any(greaterThan(s.rgb,vec3(0.))) || (s.a>0. && s.a<1.)){
        uint code=uint(round(s.g*255.));
        m.f0=code>=230u?metalF0(code,albedo):vec3(s.g);
        m.metallic=float(code>=230u);
        m.roughness=saturate(KV_ROUGHNESS*(1.-s.r));
        m.porosity=s.b<=.251?s.b*3.984:0.;
    }
    float waterFilm=wetness*KV_WET*smoothstep(.8,.99,info.w)*max(0.,n.y);
    albedo*=1.-.46*waterFilm*m.porosity;
    m.roughness=mix(m.roughness,.08,saturate(waterFilm*(1.-.7*m.porosity)));
    vec3 k=keyDir();
    vec3 tr=id==32?vec3(1.):shadowAt(p,n,KV_SHADOW_TAPS);
    vec3 local=heldLighting(p,n);
    float opening=info.w;
    vec3 diffuse=directDiffuse(p,n,tr,opening,info.z,vec3(0.))+local*KV_LAMPS;
    vec3 beam=keyLight()*tr*smoothstep(0.,.64,opening);
    diffuse+=beam*(min(max(dot(ns,k),0.),2.*max(dot(n,k),0.))-max(dot(n,k),0.));
    if(id==2 || id==10) diffuse+=beam*max(0.,-dot(n,k))*.53;
    float r=max(.045,m.roughness);
    Highlight h=Highlight(ns,v,m.f0,r*r*r*r);
    vec3 sunSpec=beam*max(0.,dot(ns,k))*ggx(h,k,.00035);
    vec3 F=m.f0+(1.-m.f0)*pow(1.-saturate(dot(ns,v)),5.);
    vec3 c=albedo*((1.-m.metallic)*(1.-F)*diffuse*base.a+.0035)+sunSpec;
    c+=F*(skyIrradiance()*opening*.49+cellFlux(p+.48*n,info.z))*(.34+.66*r);
    float glow=s.a<.999?s.a:0.;
    c+=KV_EMISSION*(5.*glow*albedo+lampTint(id)*meta.w*meta.w*(.04+3.4*albedo));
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
    c=vec3(info.zw,meta.w);
#elif KV_DEBUG == 6
    c=s.rgb;
#endif
    lit=vec4(c,r);
}
