// Reuse the wind transpose after begin2. Column coordinates follow
// the game's 32 by 32 weather lattice, relative to the camera block.
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_RAIN_FIELD) buffer RainField {
    uint columns[1024];
    uint columnRadius;
    uint slopes[];
};
int slopeIndex(ivec2 p) {return p.y*512+p.x; }
ivec2 precipitationAt(ivec2 cell) {
    ivec2 c = cell-ivec2(floor(eyePoint().xz))+16;
    if (any(greaterThanEqual(uvec2(c), uvec2(32)))) return ivec2(-1, 0);
    uint data = columns[c.y*32+c.x];
    return data == 0u ? ivec2(-1, 0) : ivec2(int(data>>2), int(data&3u));
}
