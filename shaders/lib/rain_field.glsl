// The wind transpose is dead after begin2. Reuse its binding for impacts
// until the following frame. Keep an independent roof for every column.
layout(std430,binding=2) buffer RainField {
    uint slopes[524288];
    int heights[256];
};
int slopeIndex(ivec2 p){return p.y*512+p.x;}
int topAt(ivec2 cell){
    ivec2 c=cell-ivec2(floor(eye.xz))+8;
    if(any(greaterThanEqual(uvec2(c),uvec2(16)))) return -1;
    return heights[16*c.y+c.x];
}
