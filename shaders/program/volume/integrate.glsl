#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
#define KV_FOG_COMPUTE
#include "/lib/volume/fog.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(0.125, 0.125);
// Each invocation owns an entire column. RGB = accumulated in-scatter,
// alpha = remaining transmittance. The initial per-slice source function
// is constant over the interval, not multiplied by the far-edge opacity.
void main() {
    ivec2 column_pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 cellsXY = fogCells();
    if (!camera_ready() || any(greaterThanEqual(column_pixel, cellsXY))) return;
    vec3 accumulated_radiance = vec3(0.0);
    if (isEyeInWater == 1) {
        vec3 sigma = waterAttenuation(viewerClimate());
        vec3 transmittance = vec3(1.0);
        vec3 albedo = waterParticles(viewerClimate()) / sigma;
        for (int slice_index = 0; slice_index < fogSteps; slice_index++) {
            ivec2 atlas_pixel = column_pixel + cellsXY * fogTile(slice_index);
            vec4 medium = imageLoad(colorimg7, atlas_pixel);
            vec3 segment_transmittance = exp(-sigma * medium.w);
            accumulated_radiance += transmittance * (1.0 - segment_transmittance) * albedo * medium.rgb;
            transmittance *= segment_transmittance;
            imageStore(colorimg7, atlas_pixel, vec4(accumulated_radiance, 1.0));
        }
        return;
    }
    float transmittance = 1.0;
    for (int slice_index = 0; slice_index < fogSteps; slice_index++) {
        ivec2 atlas_pixel = column_pixel + cellsXY * fogTile(slice_index);
        vec4 medium = imageLoad(colorimg7, atlas_pixel);
        float segment_transmittance = exp(-medium.w);
        accumulated_radiance += transmittance * (1.0 - segment_transmittance) * medium.rgb;
        transmittance *= segment_transmittance;
        imageStore(colorimg7, atlas_pixel, vec4(accumulated_radiance, transmittance));
    }
}
