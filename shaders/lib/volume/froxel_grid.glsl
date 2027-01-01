#ifndef KV_FROXEL_GRID
#define KV_FROXEL_GRID

// Each tile holds a radial shell for the entire view. The two compute
// passes and the compositors must agree on the last shell, even when
// the viewport does not divide evenly into fog pixels.
const int fog_tile_bits = 3;
const ivec2 fog_tiles = ivec2(1 << fog_tile_bits, 6);
const int fog_slice_count = fog_tiles.x * fog_tiles.y;
const float fog_length_scale = 4.0;
const float air_octaves = 5.0;
const float air_fog_limit = fog_length_scale * (exp2(air_octaves) - 1.0);

// The water pass still needs the scattering integral when air fog is off.
bool needs_volume_grid() {
    return KV_FOG > 0.0 || isEyeInWater == 1;
}

ivec2 fog_grid_size() {
    return max(ivec2(1), ivec2(render_extent()) / KV_FOG_PIXEL);
}

ivec2 fog_tile(int slice_index) {
    return ivec2(slice_index & (fog_tiles.x - 1), slice_index >> fog_tile_bits);
}

float fog_octaves() {
    return is_end && isEyeInWater != 1 ? 7.0 : air_octaves;
}

float fog_boundary_distance(float bin) {
    return fog_length_scale * (exp2((fog_octaves() / float(fog_slice_count)) * bin) - 1.0);
}

float fog_radial_coordinate(float range) {
    return (float(fog_slice_count) / fog_octaves()) * log2(1.0 + range / fog_length_scale);
}

float fog_limit() {
    return fog_boundary_distance(float(fog_slice_count));
}
#endif
