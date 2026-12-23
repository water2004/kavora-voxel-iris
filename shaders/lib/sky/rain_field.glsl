// Reuse the wind transpose after begin2. Column coordinates follow
// the game's 32 by 32 weather lattice, relative to the camera block.
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_RAIN_FIELD) buffer RainField {
    uint columns[1024];
    uint columnRadius;
    uint slopes[];
};
int slopeIndex(ivec2 column) {
    return column.y * 512 + column.x;
}

ivec2 precipitationAt(ivec2 cell) {
    ivec2 column_offset = cell - ivec2(floor(eyePoint().xz)) + 16;
    if (any(greaterThanEqual(uvec2(column_offset), uvec2(32)))) return ivec2(-1, 0);
    uint data = columns[column_offset.y * 32 + column_offset.x];
    return data == 0u ? ivec2(-1, 0) : ivec2(int(data >> 2), int(data & 3u));
}
