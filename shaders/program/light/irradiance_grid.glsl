// Each 2x2 footprint uses its upper-right sample. Place its centre back
// at that full-resolution pixel for reprojection and the final gather.
// On odd axes the rounding error changes sign across the viewport.
vec2 irradiance_texel(vec2 screen_uv, ivec2 size) {
    vec2 resolution = renderSize();
    vec2 sample_offset = mix(vec2(0.0), vec2(0.5), equal(resolution, 2.0 * vec2(size)));
    return (screen_uv - sample_offset / resolution) * vec2(size) - 0.5;
}
