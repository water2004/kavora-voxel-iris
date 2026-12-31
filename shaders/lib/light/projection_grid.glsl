// colortex21 is addressed in active render pixels. A regular grid sample
// or a discontinuity stores RGB irradiance with a negative alpha. Else
// RGBA stores four nonnegative weights in order (00, 10, 01, 11).
const int projection_step = 4;
const int projection_center = projection_step / 2;
// A negative float tags a shaded sample. Bias the 30-bit payload into
// [0xa0000000, 0xdfffffff] so even the endpoints are finite, normal floats.
// The first angular moment of a uniform cap has length (1 + cos(theta))/2.
// Store its half-chord separately so a narrow highlight survives quantization.
const uint projection_tag = 0xa0000000u;
float encode_lamp_moment(vec3 moment, float energy) {
    float magnitude = length(moment);
    if (magnitude <= 0.0) return uintBitsToFloat(projection_tag + (255u << 22u));
    vec2 direction = encode_octahedral(moment / magnitude);
    float half_chord = sqrt(saturate(1.0 - magnitude / max(energy, 1e-20)));
    uvec2 axis = uvec2(round(direction * 2047.0));
    uint width = uint(round(half_chord * 255.0));
    return uintBitsToFloat(projection_tag + (axis.x | (axis.y << 11u) | (width << 22u)));
}

vec3 decode_lamp_moment(vec4 sample_data) {
    uint code = floatBitsToUint(sample_data.a) - projection_tag;
    vec2 axis = vec2(code & 2047u, (code >> 11u) & 2047u) / 2047.0;
    float half_chord = float(code >> 22u) / 255.0;
    return decode_octahedral(axis) * ((1.0 - half_chord * half_chord) * luminance(sample_data.rgb));
}

// Distance in pixels from the first of the four enclosing samples.
// Tiles span whole grid intervals, so this also works in local coordinates.
ivec2 projection_offset(ivec2 pixel) {
    return (pixel - projection_center) & (projection_step - 1);
}
