#include "/lib/light/regional.glsl"
layout(local_size_x=64) in;
const ivec3 workGroups=ivec3(16384,1,1);
uniform sampler2D blockSpecular;
uniform sampler2D blockAtlas;
shared uint authored;

// The previous frame's terrain and shadow streams identify the atlas tile.
// Inspect a tile once on discovery. A single emissive texel makes its entire
// mask authoritative, including intentionally unlit pixels and cutouts.
void inspectMask(uint index){
    uint lane=gl_LocalInvocationIndex;
    if(frameCounter==0){
        if(lane==0u) spriteMasks[index]=uvec4(0u);
        return;
    }
    uvec4 entry=spriteMasks[index];
    if(entry.x==0u || entry.x==entry.z) return;
    if(lane==0u) authored=0u;
    barrier();
    vec2 mid=unpackUnorm2x16(entry.x);
    vec2 halfSize=.5*unpackUnorm2x16(entry.y);
    ivec2 size=textureSize(blockSpecular,0);
    ivec2 begin=clamp(ivec2(round((mid-halfSize)*size)),ivec2(0),size);
    ivec2 end=clamp(ivec2(round((mid+halfSize)*size)),begin,size);
    ivec2 span=end-begin;
    for(int k=int(lane);k<span.x*span.y;k+=64){
        ivec2 p=begin+ivec2(k%span.x,k/span.x);
        float a=texelFetch(blockSpecular,p,0).a;
        if(a>0. && a<1. && textureLod(blockAtlas,(vec2(p)+.5)/size,0.).a>0.){
            atomicOr(authored,1u);
            break;
        }
    }
    barrier();
    if(lane==0u) spriteMasks[index].zw=uvec2(entry.x,authored);
}
void main(){
    if(gl_WorkGroupID.x<uint(maskCount)) inspectMask(gl_WorkGroupID.x);
    uint i=gl_GlobalInvocationID.x;
    if(i<tagCount) directory[i]=0u;
    if(i<uint(activeBricks.length())) activeBricks[i]=extraBricks[i]=uvec2(0u);
    if(i<spriteCount){
        uint slot=spriteSlot(i);
        directory[slot]=directory[slot+1u]=0u;
    }
    for(uint face=0u;face<6u;face++) directory[faceBase+i+uint(cellCount)*face]=0u;
    uint slot=regionalSlot(int(i));
    directory[slot]=directory[slot+1u]=directory[slot+2u]=0u;
}
