#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/volume/froxel_grid.glsl"
layout(rgba16f) uniform image2D colorimg7;
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(0.125, 0.125);

// Integrate one ray from near to far. Each store replaces a slice from
// froxel.glsl with the cumulative in-scatter up to that slice's far edge.
// Air carries emitted radiance and optical depth integrated over a slice.
// Water carries incident radiance and length in blocks.
void main() {
    ivec2 column = ivec2(gl_GlobalInvocationID.xy);
    ivec2 columns = fog_grid_size();
    if (!needs_volume_grid() || !camera_ready() || any(greaterThanEqual(column, columns))) return;

    vec3 accumulated_radiance = vec3(0.0);
    if (isEyeInWater == 1) {
        vec4 climate = viewer_climate();
        vec3 extinction_per_block = biome_water_extinction(climate);
        vec3 scattering_albedo = water_particle_density(climate) / extinction_per_block;
        vec3 transmittance = vec3(1.0);
        for (int slice_index = 0; slice_index < fog_slice_count; slice_index++) {
            ivec2 atlas_pixel = column + columns * fog_tile(slice_index);
            vec4 incident_and_length = imageLoad(colorimg7, atlas_pixel);
            vec3 segment_transmittance = exp(-extinction_per_block * incident_and_length.a);
            accumulated_radiance += transmittance * (1.0 - segment_transmittance)
                                    * scattering_albedo * incident_and_length.rgb;
            transmittance *= segment_transmittance;
            // mist.glsl applies RGB attenuation at the exact surface range.
            // The scalar alpha channel must not attenuate that surface again.
            imageStore(colorimg7, atlas_pixel, vec4(accumulated_radiance, 1.0));
        }
        return;
    }

    float transmittance = 1.0;
    for (int slice_index = 0; slice_index < fog_slice_count; slice_index++) {
        ivec2 atlas_pixel = column + columns * fog_tile(slice_index);
        vec4 source_and_optical_depth = imageLoad(colorimg7, atlas_pixel);
        float optical_depth = source_and_optical_depth.a;
        float segment_transmittance = exp(-optical_depth);
        // Average attenuation across the slice. The thin limit also
        // covers a luminous but otherwise transparent interval.
        float attenuation = optical_depth < 0.001 ? 1.0 - 0.5 * optical_depth
                                                  : (1.0 - segment_transmittance) / optical_depth;
        accumulated_radiance += transmittance * attenuation * source_and_optical_depth.rgb;
        transmittance *= segment_transmittance;
        imageStore(colorimg7, atlas_pixel, vec4(accumulated_radiance, transmittance));
    }
}
