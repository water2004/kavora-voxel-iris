layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(128, 2, 1);
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WIND) readonly buffer WindTranspose {
    uvec2 coefficients[];
};
layout(rgba16f) uniform writeonly image2D swellImage;
layout(rgba16f) uniform writeonly image2D chopImage;
#include "/program/water/common_wind.glsl"

void saveWave(int col, int row, int band) {
    if (band == 0)
        imageStore(swellImage, ivec2(col, row), transformed(row));
    else
        imageStore(chopImage, ivec2(col, row), transformed(row));
}

void main() {
    int band = int(gl_WorkGroupID.y);
    int col = int(gl_WorkGroupID.x);
    int lane = indexInLine();
    int output_row = col + band * 128;
    inverseLine(loadHalf4(coefficients[lane + 128 * output_row]),
                loadHalf4(coefficients[lane + 64 + 128 * output_row]));
    saveWave(col, lane, band);
    saveWave(col, lane + 64, band);
}
