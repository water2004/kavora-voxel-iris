// Both TAA and external upscalers write the reconstructed layer to 10.
// Reunite it with the current ray integral for metering, bloom and lenses.
uniform sampler2D colortex10, colortex18;

vec3 resolved_radiance(vec2 uv) {
    // Foreground silhouettes were rasterized with this frame's jitter.
    // Undo it spatially so an occluding edge cannot drag the halo behind it.
    vec2 raster_uv = clamp(uv + current_jitter_uv(), 0.0, 1.0);
    return textureLod(colortex10, uv, 0.0).rgb + textureLod(colortex18, raster_uv, 0.0).rgb;
}
