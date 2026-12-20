#include "/lib/view.glsl"
#ifdef KV_ACTOR
uniform int currentRenderedItemId;
#endif
#ifdef KV_TERRAIN
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
in vec4 mc_Entity;
in vec4 at_midBlock;
in vec2 mc_midTexCoord;
#endif
#if defined(KV_TERRAIN) || defined(KV_ACTOR)
in vec4 at_tangent;
#endif
out vec2 tex;
out vec2 lm;
out vec4 vertexColor;
out vec3 faceNormal,player;
out vec4 tangent;
flat out vec2 mid,halfTile;
flat out int material;
flat out float emission;
void main(){
    vec4 view=gl_ModelViewMatrix*gl_Vertex;
    player=(gbufferModelViewInverse*view).xyz;
    tex=(gl_TextureMatrix[0]*gl_MultiTexCoord0).xy;
    lm=clamp(((gl_TextureMatrix[1]*gl_MultiTexCoord1).xy-1./32.)*(16./15.),0.,1.);
    vertexColor=gl_Color;
    mat3 basis=mat3(gbufferModelViewInverse)*gl_NormalMatrix;
    faceNormal=safeUnit(basis*gl_Normal);
    tangent=vec4(0.);
#if defined(KV_TERRAIN) || defined(KV_ACTOR)
    tangent=vec4(safeUnit(basis*at_tangent.xyz),at_tangent.w);
#endif
    material=1;
    mid=vec2(0.); halfTile=vec2(0.);
    emission=0.;
#ifdef KV_TERRAIN
    material=max(1,int(mc_Entity.x+.5));
    requestMask(material,mc_midTexCoord,tex);
    float level=opticalLevel(material,at_midBlock.w);
    emission=level/15.;
    // Visible geometry can extend beyond the shadow frustum.
    if(level>.5){
        vec3 center=player+at_midBlock.xyz/64.+cameraPositionFract;
        recordLamp(cameraPositionInt+ivec3(floor(center)),material,uint(round(level)));
    }
    mid=mc_midTexCoord; halfTile=abs(tex-mid);
    if(material==10 || material==2) {
        vec3 q=cameraPosition+player;
        float f=material==2?.3:smoothstep(.0,.9,.5-at_midBlock.y/64.);
        vec2 motion=vec2(sin(q.x*.51+q.z*.27+frameTimeCounter*2.1),cos(q.z*.51+frameTimeCounter*1.46));
        player.xz+=motion*f*(.026+.042*rainStrength)*lm.y;
        view=gbufferModelView*vec4(player,1.);
    }
#elif defined(KV_ACTOR)
    material=16;
    if(currentRenderedItemId==80) emission=1.;
#elif defined(KV_HAND)
    material=32;
#endif
    gl_Position=gl_ProjectionMatrix*view;
    gl_Position.xy+=2.*currentJitter()*gl_Position.w;
}
