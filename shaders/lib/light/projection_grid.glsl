// colortex18 is addressed in active render pixels. A regular grid sample
// or a discontinuity stores RGB irradiance with a negative alpha. Else
// RGBA stores four nonnegative weights in order (00, 10, 01, 11).
const int projection_step = 4;
const int projection_center = projection_step / 2;
const float irradiance_marker = -1.0;

// Distance in pixels from the first of the four enclosing samples.
// Tiles span whole grid intervals, so this also works in local coordinates.
ivec2 projection_offset(ivec2 pixel) {
    return (pixel - projection_center) & (projection_step - 1);
}
