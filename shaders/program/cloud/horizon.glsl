#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_CONVECTION) readonly buffer RemoteConvection {
    uint remoteData[];
};
layout(rg8) uniform writeonly image3D outerOut;

// Compress a coarse column to the probability of a visible interface and
// its average lighting, premultiplied for trilinear sampling. One eighth
// of the absolute rows advance per update, plus everything newly exposed.
void main() {
    ivec2 local = ivec2(gl_GlobalInvocationID.xy);
    ivec2 cell = farCell(local);
    if (cloudRelight == 0 && !farNew(local) && (cell.y & 7) != ((frameCounter * 5) & 7)) return;
    vec4 air = columnClimate(farBlock(cell));
    float front = deckFraction();
    float water = layerWater(front, air.w);
    float optical_depth = 0.0;
    for (int layer_index = 15; layer_index >= 0; layer_index--) {
        ivec3 output_cell = ivec3(cell & 511, layer_index);
        vec4 mass = unpackUnorm4x8(remoteData[flatten(output_cell, ivec2(512))]);
        float height_cell = 8.0 * (float(layer_index) + 0.5);
        vec4 field = mass * convectiveGrowth(height_cell, air.xy, mass);
        if (water > 0.0) addDeck(field, air, height_cell, front, water);
        float layer_thickness = cloudHeight(height_cell + 4.0) - cloudHeight(height_cell - 4.0);
        float optical = cloud_extinction() * layer_thickness * field.g;
        // Approximate the probability that an eroded sample survives,
        // instead of converting every partially occupied cell to fog.
        float profile = max(0.001, field.r);
        float kind = field.b / profile;
        float halfP = 0.108 + 0.118 * kind;
        float chance = exp2(-pow(halfP / profile, 2.25 + 4.0 * kind * kind));
        float alpha = chance * (1.0 - exp(-1.55 * optical));
        float illumination = exp(-0.33 * optical_depth - 0.094 * optical);
        imageStore(outerOut, output_cell, vec4(alpha, alpha * illumination, 0.0, 0.0));
        optical_depth += chance * optical;
    }
}
