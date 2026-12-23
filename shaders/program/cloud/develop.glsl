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
    int level = id.z >> 4;
    int first = (id.z & 15) * 8;
    if (!cloudRefresh(level) && !cloudNew(id.xy, level)) return;
    int lane = int(gl_LocalInvocationIndex);
    if (lane < 8) occupied[lane] = 0u;
    ivec2 cell = (cloudWindow[level].xy + id.xy - 128) & 255;
    vec4 air = loadHalf4(columns[flatten(ivec3(cell, level), ivec2(256))]);
    float front = deckFraction();
    float water = layerWater(front, air.w);
    bool bank =
        front > 0.0001 && cloudHeight(float(first + 8)) > air.z && cloudHeight(float(first)) < air.z + air.w;
    int quadrant = ((cell.x >> 2) & 1) + 2 * ((cell.y >> 2) & 1);
    barrier();
    uint mask = 0u;
    for (int slice_index = 0; slice_index < 8; slice_index++) {
        ivec3 texel = ivec3(cell, level * 128 + first + slice_index);
        vec4 mass = texelFetch(structureTex, texel, 0);
        // Moist air activates each convective shaft from the bottom.
        // Threshold and material channels were both premultiplied by P.
        float growth = convectiveGrowth(float(first + slice_index) + 0.5, air.xy, mass);
        vec4 field = vec4(mass.rgb, texelFetch(insideTex, texel, 0).r) * growth;
        if (bank) addDeck(field, air, float(first + slice_index) + 0.5, front, water);
        imageStore(materialOut, texel, field);
        if (field.r >= 0.5 / 255.0) mask |= 1u << (slice_index >> 2);
    }
    if ((mask & 1u) != 0u) atomicOr(occupied[quadrant], 1u);
    if ((mask & 2u) != 0u) atomicOr(occupied[quadrant + 4], 1u);
    barrier();
    if (lane < 8) {
        ivec2 tile = (cell >> 3) * 2 + ivec2(lane & 1, (lane >> 1) & 1);
        bricks[flatten(ivec3(tile, level * 32 + first / 4 + lane / 4), ivec2(64))] = occupied[lane];
    }
}
