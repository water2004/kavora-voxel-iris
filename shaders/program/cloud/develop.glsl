#include "/lib/cloud/cloud_grid.glsl"
uniform sampler3D structureTex;
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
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
shared uint occupied[8];
void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    int level = id.z / cloud_tasks_per_column;
    int first = (id.z % cloud_tasks_per_column) * cloud_slices_per_task;
    if (!cloudRefresh(level) && !cloudNew(id.xy, level)) return;
    int lane = int(gl_LocalInvocationIndex);
    if (lane < 8) occupied[lane] = 0u;
    ivec2 column = cloud_column(level, id.xy);
    vec4 air = loadHalf4(columns[climate_column_index(level, column)]);
    float front = deckFraction();
    float water = layerWater(front, air.w);
    bool bank = front > 0.0001 && cloudHeight(float(first + cloud_slices_per_task)) > air.z
                && cloudHeight(float(first)) < air.z + air.w;
    // A group covers 2x2 bricks across and two bricks vertically.
    // Scrolling by a whole group keeps their low bits aligned at the seam.
    ivec2 brick_xz = wrapped_cloud_column(column) / cloud_brick_edge;
    int quadrant = (brick_xz.x & 1) + 2 * (brick_xz.y & 1);
    barrier();
    uint mask = 0u;
    for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
        ivec3 texel = cloud_material_texel(level, column, first + slice_index);
        vec4 mass = texelFetch(structureTex, texel, 0);
        // Moist air activates each convective shaft from the bottom.
        // Threshold and material channels were both premultiplied by P.
        float growth = convectiveGrowth(float(first + slice_index) + 0.5, air.xy, mass);
        vec4 field = vec4(mass.rgb, texelFetch(insideTex, texel, 0).r) * growth;
        if (bank) addDeck(field, air, float(first + slice_index) + 0.5, front, water);
        imageStore(materialOut, texel, field);
        if (field.r >= 0.5 / 255.0) mask |= 1u << (slice_index / cloud_brick_edge);
    }
    if ((mask & 1u) != 0u) atomicOr(occupied[quadrant], 1u);
    if ((mask & 2u) != 0u) atomicOr(occupied[quadrant + 4], 1u);
    barrier();
    if (lane < 8) {
        ivec2 tile = (brick_xz & ~1) + ivec2(lane & 1, (lane >> 1) & 1);
        int layer = first / cloud_brick_edge + lane / 4;
        bricks[cloud_brick_index(cloud_brick_texel(level, tile, layer))] = occupied[lane];
    }
}
