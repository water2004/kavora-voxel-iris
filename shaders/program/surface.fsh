#include "/lib/view.glsl"
uniform sampler2D gtexture;
uniform sampler2D normals, specular;
uniform float alphaTestRef;
uniform vec4 entityColor;
in vec2 tex,lm;
in vec4 vertexColor;
in vec3 faceNormal,player;
in vec4 tangent;
flat in vec2 mid;
flat in int material;
flat in float emission;
#ifdef KV_TRANSPARENT
/* RENDERTARGETS: 4,5 */
layout(location=0) out vec4 front;
layout(location=1) out vec4 interfaceData;
#else
/* RENDERTARGETS: 0,1,2,3 */
layout(location=0) out vec4 base;
layout(location=1) out vec4 surface;
layout(location=2) out vec4 spec;
layout(location=3) out vec4 attributes;
#endif
vec2 relief(vec2 st,mat3 tbn,vec2 dx,vec2 dy) {
#if defined(KV_PARALLAX) && defined(KV_TERRAIN) && !defined(KV_TRANSPARENT)
    float fade=1.-smoothstep(7.,22.,length(player));
    vec3 v=normalize(-player)*tbn;
    if(fade<=0. || v.z<.05 || material==2 || material==10) return st;
    vec2 local=st-mid;
    vec2 size=2.*abs(vec2(dot(local,vec2(dFdy(st.y),-dFdy(st.x))),dot(local,vec2(-dFdx(st.y),dFdx(st.x)))));
    float area=abs(dx.x*dy.y-dx.y*dy.x);
    if(area<1e-14) return st;
    vec2 uvPerBlock=vec2(length(vec2(dx.x,dy.x)),length(vec2(dx.y,dy.y)))/
        max(vec2(.00001),vec2(length(vec2(dot(dFdx(player),tbn[0]),dot(dFdy(player),tbn[0]))),
                              length(vec2(dot(dFdx(player),tbn[1]),dot(dFdy(player),tbn[1])))));
    vec2 halfTile=.5*uvPerBlock;
    vec2 unit=.5/vec2(textureSize(normals,0));
    vec2 span=max(halfTile-unit,vec2(0.));
    if(any(greaterThan(abs(local),halfTile)) || any(lessThan(halfTile,unit))) return st;
    float top=textureGrad(normals,st,dx,dy).a;
    if(top<.004 || top>=.999) return st;
    vec2 stepUv=-v.xy/max(.24,v.z)*uvPerBlock*(KV_HEIGHT*fade);
    float a=0.,b=0.;
    for(int i=1;i<=20;i++){
        b=float(i)/20.;
        vec2 q=mid+clamp(local+stepUv*b,-span,span);
        if(b>=1.-textureGrad(normals,q,dx,dy).a) break;
        a=b;
    }
    for(int j=0;j<4;j++){
        float m=.5*(a+b);
        vec2 q=mid+clamp(local+stepUv*m,-span,span);
        if(m>=1.-textureGrad(normals,q,dx,dy).a) b=m; else a=m;
    }
    return mid+clamp(local+stepUv*b,-span,span);
#else
    return st;
#endif
}
void main(){
    vec3 n=length(faceNormal)>.1?normalize(faceNormal):safeUnit(cross(dFdx(player),dFdy(player)));
    if(dot(n,player)>0.) n=-n;
    vec3 t=safeUnit(tangent.xyz-dot(tangent.xyz,n)*n);
    mat3 tbn=mat3(t,safeUnit(cross(n,t))*sign(tangent.w),n);
    vec2 dx=dFdx(tex),dy=dFdy(tex);
    vec2 st=relief(tex,tbn,dx,dy);
    vec4 c=textureGrad(gtexture,st,dx,dy)*vertexColor;
#if defined(KV_ACTOR) || defined(KV_HAND)
    c.rgb=mix(c.rgb,entityColor.rgb,entityColor.a);
#endif
#ifdef KV_TRANSPARENT
    if(c.a<.001 && material!=14) discard;
    front=c;
    interfaceData=vec4(octEncode(n),float(material)/255.,lm.y);
#else
    if(c.a<max(.01,alphaTestRef)) discard;
    vec4 normalMap=textureGrad(normals,st,dx,dy);
    vec4 s=textureGrad(specular,st,dx,dy);
    vec3 ns=n;
    float ao=1.;
    vec2 xy=(normalMap.xy*255.-128.)/127.;
    if(dot(t,t)>.5 && dot(xy,xy)<1.04){
        xy*=KV_NORMAL;
        ns=safeUnit(tbn*vec3(xy,sqrt(max(.001,1.-dot(xy,xy)))));
        ao=normalMap.b;
    }
    base=vec4(c.rgb,ao);
    surface=vec4(octEncode(ns),lm);
    spec=s;
    attributes=vec4(octEncode(n),float(material)/255.,emission);
#endif
}
