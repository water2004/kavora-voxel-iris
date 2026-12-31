#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"
#include "/lib/cloud/ice_field.glsl"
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
    if (refreshOpticalDepth == 0 && !farNew(local) && (cell.y & 7) != ((frameCounter * 5) & 7)) return;
    ivec2 center = farBlock(cell);
    vec4 air = columnClimate(center);
    float front = deckFraction();
    float water = layerWater(front, air.w);
    // Beyond the detailed rings the lighting is a single hemispherical
    // estimate. Project the ice at the middle of the sunlit deck once per
    // column, keeping the same broad extinction law as the liquid above.
    vec2 horizontal = vec2(center - cloudWindow[3].xy * int(cloudResidual[3].z)) - cloudResidual[3].xy;
    float height = 0.5 * (CLOUD_BEAM_HEIGHTS.x + CLOUD_BEAM_HEIGHTS.y);
    float optical_depth = incidentIceDepth(vec3(horizontal.x, height, horizontal.y), cloudLight());
    for (int layer_index = 15; layer_index >= 0; layer_index--) {
        ivec3 output_cell = ivec3(cell & 511, layer_index);
        vec4 mass = unpackUnorm4x8(remoteData[flatten(output_cell, ivec2(512))]);
        float height_cell = 8.0 * (float(layer_index) + 0.5);
        vec4 field = mass * convectiveGrowth(height_cell, air.xy, mass.w);
        if (water > 0.0) addDeck(field, air, height_cell, front, water);
        float layer_thickness = cloudHeight(height_cell + 4.0) - cloudHeight(height_cell - 4.0);
        float optical = cloud_extinction() * layer_thickness * field.g;
        float chance = surviving_cloud_fraction(field);
        float alpha = chance * (1.0 - exp(-1.55 * optical));
        float illumination = exp(-0.33 * optical_depth - 0.094 * optical);
        imageStore(outerOut, output_cell, vec4(alpha, alpha * illumination, 0.0, 0.0));
        optical_depth += chance * optical;
    }
}
