#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"
#include "/lib/cloud/ice_field.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_CONVECTION) readonly buffer RemoteConvection {
    uint remote_convection[];
};
layout(rg8) uniform writeonly image3D outerOut;

// Compress a coarse column to the probability of a visible interface and
// its average lighting, premultiplied for trilinear sampling. One eighth
// of the absolute rows advance per update, plus everything newly exposed.
void main() {
    ivec2 local = ivec2(gl_GlobalInvocationID.xy);
    ivec2 cell = outer_column(local);
    if (refresh_optical_depth == 0 && !is_new_outer_column(local) && (cell.y & 7) != ((frameCounter * 5) & 7)) return;
    ivec2 center = outer_column_center(cell);
    CloudColumn forecast = forecast_column(center);
    float coverage = deck_fraction();
    float water = deck_water(coverage, forecast.deck_thickness);
    // Beyond the detailed rings the lighting is a single hemispherical
    // estimate. Project the ice at the middle of the sunlit deck once per
    // column, keeping the same broad extinction law as the liquid above.
    ivec2 anchor = cloud_windows[outer_level].xy * int(cloud_grid_offsets[outer_level].z);
    vec2 horizontal = vec2(center - anchor) - cloud_grid_offsets[outer_level].xy;
    float height = 0.5 * (CLOUD_BEAM_HEIGHTS.x + CLOUD_BEAM_HEIGHTS.y);
    float optical_depth = incident_ice_depth(vec3(horizontal.x, height, horizontal.y), cloud_light_direction());
    for (int layer_index = outer_layers - 1; layer_index >= 0; layer_index--) {
        ivec3 output_cell = ivec3(wrapped_outer_column(cell), layer_index);
        vec4 formation = unpackUnorm4x8(remote_convection[convection_index(output_cell)]);
        float height_cell = outer_height_stride * (float(layer_index) + 0.5);
        vec4 field = develop_cloud_sample(forecast, height_cell, formation, 0.0, coverage, water);
        const float half_layer = 0.5 * outer_height_stride;
        float layer_thickness = cloud_altitude(height_cell + half_layer) - cloud_altitude(height_cell - half_layer);
        float optical = cloud_extinction() * layer_thickness * field.g;
        float chance = surviving_cloud_fraction(field);
        float alpha = chance * (1.0 - exp(-1.55 * optical));
        float illumination = exp(-0.33 * optical_depth - 0.094 * optical);
        imageStore(outerOut, output_cell, vec4(alpha, alpha * illumination, 0.0, 0.0));
        optical_depth += chance * optical;
    }
}
