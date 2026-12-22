#include "/lib/view.glsl"
uniform sampler2D gtexture;
uniform sampler2D normals, specular;
uniform float alphaTestRef;
uniform vec4 entityColor;
in vec2 tex,lm;
in vec4 vertexColor;
in vec3 faceNormal,player;
in vec4 tangent;
flat in vec2 mid,halfTile;
flat in int material;
flat in float emission;
flat in float maskFill;
#if (defined(KV_ACTOR) || defined(KV_HAND)) && defined(IRIS_INLINE_GLINT)
#include "/lib/glint.glsl"
#define KV_INLINE
#endif
#ifdef KV_TRANSPARENT
#include "/lib/interface.glsl"
#ifdef KV_INLINE
/* RENDERTARGETS: 4,5,8 */
layout(location=2) out vec4 glintLayer;
#else
/* RENDERTARGETS: 4,5 */
#endif
layout(location=0) out vec4 front;
layout(location=1) out vec4 interfaceData;
#else
#ifdef KV_INLINE
/* RENDERTARGETS: 0,1,2,3,8 */
layout(location=4) out vec4 glintLayer;
#else
/* RENDERTARGETS: 0,1,2,3 */
#endif
layout(location=0) out vec4 base;
layout(location=1) out vec4 surface;
layout(location=2) out vec4 spec;
layout(location=3) out vec4 attributes;
#endif
#include "/lib/relief.glsl"
void main(){
    vec3 n=length(faceNormal)>.1?normalize(faceNormal):safeUnit(cross(dFdx(player),dFdy(player)));
    if(dot(n,player)>0.) n=-n;
    vec3 t=safeUnit(tangent.xyz-dot(tangent.xyz,n)*n);
    // Iris encodes the sign relative to T cross N, with V increasing down the sprite.
    mat3 tbn=mat3(t,safeUnit(cross(t,n))*sign(tangent.w),n);
    vec2 dx=dFdx(tex),dy=dFdy(tex);
#ifdef KV_UPSCALE
    // Keep the source texture footprint tied to the resolved pixel grid.
    dx*=sceneScale().x;
    dy*=sceneScale().y;
#endif
    vec3 side;
    float visibility,pomDist;
    vec2 st=relief(tex,tbn,dx,dy,side,visibility,pomDist);
    vec4 c=textureGrad(gtexture,st,dx,dy);
#ifdef KV_TERRAIN
    c.rgb*=vertexColor.rgb;
#else
    c*=vertexColor;
#endif
#ifdef KV_INLINE
    glintLayer=vec4(inlineGlint(),0.);
#endif
#if defined(KV_ACTOR) || defined(KV_HAND)
    c.rgb=mix(c.rgb,entityColor.rgb,entityColor.a);
#endif
#ifdef KV_TRANSPARENT
    if(c.a<.001 && material!=14) discard;
    front=c;
    interfaceData=packInterface(octEncode(n),uint(material),lm.y,false);
#else
    if(c.a<max(.01,alphaTestRef)) discard;
    vec4 normalMap=textureGrad(normals,st,dx,dy);
    // Metal IDs and emission sentinels must survive sampler filtering.
    vec2 specSize=vec2(textureSize(specular,0));
    float footprint=max(length(dx*specSize),length(dy*specSize));
    int lod=clamp(int(round(log2(max(footprint,1.)))),0,textureQueryLevels(specular)-1);
    ivec2 dim=textureSize(specular,lod);
    vec4 s=texelFetch(specular,clamp(ivec2(st*dim),ivec2(0),dim-1),lod);
    vec3 ns=n;
    float ao=1.;
    vec2 xy=(normalMap.xy*255.-128.)/127.;
    if(dot(t,t)>.5 && dot(xy,xy)<1.04){
        xy*=KV_NORMAL;
        ns=safeUnit(tbn*vec3(xy,sqrt(max(.001,1.-dot(xy,xy)))));
        ao=normalMap.b;
    }
    if(dot(side,side)>0.) ns=safeUnit(mix(ns,side,KV_PARALLAX_SIDE));
#ifdef KV_TERRAIN
    ao*=vertexColor.a;
#endif
    base=vec4(c.rgb,ao);
    surface=vec4(octEncode(ns),lm);
    spec=s;
    attributes=vec4(octEncode(n),(float(material)*256.+round(clamp(pomDist,0.,1.)*255.))/65535.,(round(emission*15.)+16.*round(visibility*255.)+4096.*ceil(15.*clamp(maskFill,0.,1.)))/65535.);
#endif
}
