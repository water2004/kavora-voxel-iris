#include "/lib/cell.glsl"
uniform mat4 shadowModelViewInverse;
uniform sampler2D gtexture;
#ifdef KV_TERRAIN
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
in vec4 at_midBlock;
in vec4 at_tangent;
#include "/lib/light/capture.glsl"
in vec2 mc_midTexCoord;
in vec4 mc_Entity;
layout(r32ui) uniform uimage3D sceneOut,shapeOut;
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
    requestMask(material,mc_midTexCoord,tex);
    float level=opticalLevel(material,at_midBlock.w);
    if(level>.5) recordLamp(cameraPositionInt+ivec3(floor(center+cameraPositionFract)),material,uint(round(level)));
    ivec3 size=imageSize(sceneOut);
    ivec3 cell=ivec3(floor(cellSpace(center)));
    if(resident(cell,size)) {
        // Publish once from the low UV corner. A water face must not
        // replace the cutout carried by a waterlogged plant.
        if(material!=14 && all(lessThan(tex,mc_midTexCoord))){
            mat3 basis=mat3(shadowModelViewInverse)*gl_NormalMatrix;
            recordFace(cell,basis*gl_Normal,basis*at_tangent.xyz,at_tangent.w,mc_midTexCoord,2.*(mc_midTexCoord-tex),vertexColor.rgb);
        }
        vec3 c=textureLod(gtexture,mc_midTexCoord,2.).rgb*vertexColor.rgb;
        // The shadow stream supplies actual model endpoints, including modded
        // meshes. Keep the occupied coordinates on each axis and an estimate
        // of adjacent sky light when no Java block model is available.
        ivec3 q=ivec3(clamp(round(4.-at_midBlock.xyz*.125),0.,8.));
        uint sky=uint(clamp(round((gl_TextureMatrix[1]*gl_MultiTexCoord1).y*4.),0.,4.));
        uint axes=(1u<<q.x)|(1u<<(9+q.y))|(1u<<(18+q.z));
        imageAtomicOr(shapeOut,cell,axes|(1u<<(27u+sky)));
        imageAtomicMax(sceneOut,cell,encodeCell(material,level,c));
    }
#endif
    float stretch=.16+.84*length(gl_Position.xy);
    gl_Position.xy/=stretch;
    gl_Position.z*=.35;
}
