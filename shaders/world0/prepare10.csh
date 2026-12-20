#version 430 compatibility
#define KV_OVERWORLD
#include "/lib/light/scene.glsl"
#include "/lib/rain_field.glsl"
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(64,64,1);
void main(){
    if(rainStrength<=0.) return;
    ivec2 p=ivec2(gl_GlobalInvocationID.xy);
    int i=slopeIndex(p);
    if(KV_RIPPLES>0.) slopes[i]=slopes[i+262144]=0u;
    if(i<1024) columns[i]=0u;
    if(i==0) columnRadius=0u;
}
