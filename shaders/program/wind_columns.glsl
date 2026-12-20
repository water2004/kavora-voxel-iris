layout(local_size_x=8,local_size_y=8) in;
const ivec3 workGroups=ivec3(128,2,1);
layout(rgba16f) uniform image2D windScratch;
layout(rgba16f) uniform writeonly image2D swellImage;
layout(rgba16f) uniform writeonly image2D chopImage;
#include "/lib/wind.glsl"

void saveWave(int col,int row,int band) {
    if (band==0) imageStore(swellImage,ivec2(col,row),transformed(row));
    else imageStore(chopImage,ivec2(col,row),transformed(row));
}

void main() {
    int band = int(gl_WorkGroupID.y);
    int col = int(gl_WorkGroupID.x);
    int lane = indexInLine();
    int y = col+band*128;
    inverseLine(imageLoad(windScratch,ivec2(lane,y)),imageLoad(windScratch,ivec2(lane+64,y)));
    saveWave(col,lane,band);
    saveWave(col,lane+64,band);
}
