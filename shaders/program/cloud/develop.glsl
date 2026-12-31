#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_column.glsl"
#include "/lib/core/bindings.glsl"
uniform sampler3D structureTex;
layout(std430, binding = KV_BIND_CLIMATE) readonly buffer Climate {
    uvec2 columns[];
};
uniform sampler3D insideTex;
layout(rgba8) uniform writeonly image3D materialOut;
layout(std430, binding = KV_BIND_OCCUPANCY) writeonly buffer Occupancy {
    uint bricks[];
};

// Promote one ring at a time, including its occupancy. New columns and
// discontinuous changes become visible in this same submission. The old
// field remains valid in the other rings, including its distance bound.
const int bricks_across = int(gl_WorkGroupSize.x) / cloud_brick_edge;
const int bricks_per_plane = bricks_across * (int(gl_WorkGroupSize.y) / cloud_brick_edge);
const int bricks_per_group = bricks_per_plane * (cloud_slices_per_task / cloud_brick_edge);
shared uint occupied[bricks_per_group];
void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    int level = id.z / cloud_tasks_per_column;
    int first = (id.z % cloud_tasks_per_column) * cloud_slices_per_task;
    if (!cloud_refresh_due(level) && !is_new_cloud_column(id.xy, level)) return;
    int lane = int(gl_LocalInvocationIndex);
    if (lane < bricks_per_group) occupied[lane] = 0u;
    ivec2 column = cloud_column(level, id.xy);
    CloudColumn forecast = unpack_cloud_column(columns[climate_column_index(level, column)]);
    float coverage = deck_fraction();
    float bottom = cloud_altitude(float(first));
    float top = cloud_altitude(float(first + cloud_slices_per_task));
    if (coverage <= 0.0001 || top <= forecast.deck_base || bottom >= forecast.deck_base + forecast.deck_thickness)
        coverage = 0.0;
    float water = deck_water(coverage, forecast.deck_thickness);
    // A group covers 2x2 bricks across and two bricks vertically.
    // Scrolling by a whole group keeps their low bits aligned at the seam.
    ivec2 brick_xz = wrapped_cloud_column(column) / cloud_brick_edge;
    int quadrant = (brick_xz.x & 1) + 2 * (brick_xz.y & 1);
    barrier();
    uint mask = 0u;
    for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
        ivec3 texel = cloud_material_texel(level, column, first + slice_index);
        float height_cell = float(first + slice_index) + 0.5;
        vec4 formation = texelFetch(structureTex, texel, 0);
        float interior_depth = texelFetch(insideTex, texel, 0).r;
        vec4 field = develop_cloud_sample(forecast, height_cell, formation, interior_depth, coverage, water);
        imageStore(materialOut, texel, field);
        if (field.r >= 0.5 / 255.0) mask |= 1u << (slice_index / cloud_brick_edge);
    }
    if ((mask & 1u) != 0u) atomicOr(occupied[quadrant], 1u);
    if ((mask & 2u) != 0u) atomicOr(occupied[quadrant + bricks_per_plane], 1u);
    barrier();
    if (lane < bricks_per_group) {
        ivec2 tile = (brick_xz & ~1) + ivec2(lane & 1, (lane >> 1) & 1);
        int layer = first / cloud_brick_edge + lane / bricks_per_plane;
        bricks[cloud_brick_index(cloud_brick_texel(level, tile, layer))] = occupied[lane];
    }
}
