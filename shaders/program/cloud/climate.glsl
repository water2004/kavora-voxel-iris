#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_CLIMATE) writeonly buffer Climate {
    uvec2 columns[];
};

void main() {
    ivec3 output_cell = ivec3(gl_GlobalInvocationID);
    int level = output_cell.z;
    ivec2 cell = cloud_column(level, output_cell.xy);
    columns[climate_column_index(level, cell)] = storeHalf4(columnClimate(cloudBlock(cell, level)));
}
