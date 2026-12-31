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

void store_wave_texel(int column, int row, int band) {
    if (band == 0)
        imageStore(swellImage, ivec2(column, row), fft_result(row));
    else
        imageStore(chopImage, ivec2(column, row), fft_result(row));
}

void main() {
    int band = int(gl_WorkGroupID.y);
    int column = int(gl_WorkGroupID.x);
    int lane = fft_lane();
    int opposite = lane + FFT_SIZE / 2;
    inverse_wave_line(unpack_half4(coefficients[wave_coefficient_index(lane, column, band)]),
                      unpack_half4(coefficients[wave_coefficient_index(opposite, column, band)]));
    store_wave_texel(column, lane, band);
    store_wave_texel(column, opposite, band);
}
