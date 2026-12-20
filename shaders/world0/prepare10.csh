#version 430 compatibility
#define KV_OVERWORLD
#include "/lib/light/scene.glsl"
#include "/lib/rain_field.glsl"
layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(64,64,1);
void main(){
    if(rainStrength<=0. || KV_RIPPLES<=0.) return;
    ivec2 p=ivec2(gl_GlobalInvocationID.xy);
    slopes[slopeIndex(p)]=slopes[slopeIndex(p)+262144]=0u;
    if(any(greaterThanEqual(p,ivec2(16)))) return;
    ivec2 cell=p+ivec2(floor(eye.xz))-8;
    int roof=-1;
    for(int y=extent.y-1;y>=0;y--){
        uvec2 v=worldLoad(ivec3(cell.x,y,cell.y));
        uint kind=worldKind(v);
        if(kind==KV_AIR || kind==KV_THIN) continue;
        if((kind==KV_WATER || kind==KV_SOLID) && skyAccess(v)>.5) roof=y+1;
        break;
    }
    heights[p.y*16+p.x]=roof;
}
