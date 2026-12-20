#include "/lib/light/regional.glsl"
layout(local_size_x=64) in;
const ivec3 workGroups=ivec3(16384,1,1);
void main(){
    uint i=gl_GlobalInvocationID.x;
    if(i<uint(lampTags.length())) lampTags[i]=0u;
    if(i<uint(activeBricks.length())) activeBricks[i]=uvec2(0u);
    if(i<uint(spriteRect.length())) spriteRect[i]=uvec2(0u);
    for(uint face=0u;face<6u;face++) faceRefs[i+1048576u*face]=0u;
    regional[3u*i]=0u;
    regional[3u*i+1u]=0u;
    regional[3u*i+2u]=0u;
}
