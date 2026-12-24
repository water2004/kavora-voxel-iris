uniform sampler2D shadowRanks;

// Blue-noise sample offsets advance independently of the 8-phase camera.
// Unsigned wraparound keeps precision independent of session length.
vec2 blue_noise_pair(ivec2 pixel, bool animate) {
    vec2 rank = texelFetch(shadowRanks, pixel % textureSize(shadowRanks, 0), 0).rg;
    vec2 shift = (rank * 255.0 + 0.5) / 256.0;
    uvec2 stepper = uint(frameCounter) * uvec2(0xc13fa9a9u, 0x91e10da5u);
    return animate ? fract(shift + vec2(stepper >> 8) * (1.0 / 16777216.0)) : shift;
}
