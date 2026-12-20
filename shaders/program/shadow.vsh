#include "/lib/cell.glsl"
uniform mat4 shadowModelViewInverse;
uniform sampler2D gtexture;
#ifdef KV_TERRAIN
in vec4 at_midBlock;
in vec2 mc_midTexCoord;
in vec4 mc_Entity;
layout(r32ui) uniform uimage3D sceneOut;
#endif
out vec2 tex;
out vec4 vertexColor;
flat out int material;
void main(){
    vec4 pos=gl_ModelViewMatrix*gl_Vertex;
    gl_Position=gl_ProjectionMatrix*pos;
    tex=(gl_TextureMatrix[0]*gl_MultiTexCoord0).xy;
    vertexColor=gl_Color;
    material=0;
#ifdef KV_TERRAIN
    material=max(0,int(mc_Entity.x+.5));
    vec3 center=(shadowModelViewInverse*pos).xyz+at_midBlock.xyz/64.;
    ivec3 size=imageSize(sceneOut);
    ivec3 cell=ivec3(floor(cellSpace(center,size)));
    if(resident(cell,size)) {
        vec3 c=textureLod(gtexture,mc_midTexCoord,2.).rgb*vertexColor.rgb;
        imageAtomicMax(sceneOut,cell,encodeCell(material,clamp(at_midBlock.w,0.,15.),c));
    }
#endif
    float stretch=.16+.84*length(gl_Position.xy);
    gl_Position.xy/=stretch;
    gl_Position.z*=.35;
}
