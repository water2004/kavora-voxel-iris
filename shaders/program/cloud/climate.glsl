#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"
#include "/lib/storage.glsl"
layout(std430,binding=3) writeonly buffer Climate { uvec2 columns[]; };

void main() {
    ivec3 p=ivec3(gl_GlobalInvocationID);
    int level=p.z;
    ivec2 cell=cloudWindow[level].xy+p.xy-128;
    columns[flatten(ivec3(cell&255,level),ivec2(256))]=storeHalf4(columnClimate(cloudBlock(cell,level)));
}
