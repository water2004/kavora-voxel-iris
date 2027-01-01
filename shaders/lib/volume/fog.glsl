#include "/lib/volume/froxel_grid.glsl"
uniform sampler2D colortex7;

// A sample stores the integral through the far edge of its shell.
// The virtual sample before the first edge is transparent air.
vec4 sample_fog_slice(vec2 xy, int slice_index) {
    if (slice_index < 0) return vec4(0.0, 0.0, 0.0, 1.0);
    vec2 size = fog_grid_size();
    vec2 atlas_position = vec2(fog_tile(slice_index)) + clamp(xy * size, vec2(0.5), size - 0.5) / size;
    return textureLod(colortex7, atlas_position * size / vec2(textureSize(colortex7, 0)), 0.0);
}

vec4 sample_fog(vec2 uv, float range) {
    if (!needs_volume_grid()) return vec4(0.0, 0.0, 0.0, 1.0);
    float layer = clamp(fog_radial_coordinate(range), 0.0, float(fog_slice_count));
    int slice_index = min(int(layer), fog_slice_count - 1);
    return mix(sample_fog_slice(uv, slice_index - 1), sample_fog_slice(uv, slice_index), layer - float(slice_index));
}
