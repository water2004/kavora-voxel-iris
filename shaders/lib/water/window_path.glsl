// Composite has consumed the lamp field and opaque material inputs.
// At glass pixels the window pass reuses them until composition:
// 18.rgb = transmission, 18.a = apparent depth for motion.
// 21.rgb = camera light, sky direction or water point, 21.a = distance for fog.
//  2.rgb = sqrt(reflectance), 2.a = endpoint type.
//  1 = receiver motion. Wet endpoints temporarily store direction and water normal.
//  4.rgb = print radiance, 4.a = whether the print owns motion.
// The water pass replaces a wet endpoint with its shaded radiance,
// preserving the air distance for fog. At direct water pixels 21 stores
// radiance and an optical motion tag instead.
const int window_surface = 0;
const int window_sky = 1;
const int window_water = 2;
const int window_submerged = 3;

// A terminal ray only needs one RGB payload. Keep the discriminator
// beside it until the pass writes the pair into attachments 2 and 21.
struct WindowEndpoint {
    int target;
    vec3 payload;  // surface radiance, sky direction or water entry in camera-relative blocks
};

// A submerged exit is already travelling in water. Only an exposed
// water surface needs a normal for its second Fresnel split.
vec4 encode_water_axes(int target, vec3 direction, vec3 normal) {
    vec2 boundary = target == window_water ? encode_octahedral(normal) : vec2(0.5);
    return vec4(encode_octahedral(direction), boundary);
}

void decode_water_axes(int target, vec4 axes, out vec3 direction, out vec3 normal) {
    direction = decode_octahedral(axes.xy);
    normal = target == window_water ? decode_octahedral(axes.zw) : vec3(0.0);
}

vec3 decode_window_reflectance(vec3 encoded) {
    return encoded * encoded;
}

vec4 encode_window_reflection(vec3 reflection, int target) {
    return vec4(sqrt(reflection), float(target) / 255.0);
}

int window_target(vec4 encoded_reflection) {
    return int(round(encoded_reflection.a * 255.0));
}

bool reaches_water(int target) {
    return target == window_water || target == window_submerged;
}

// Store lit decoration in the vacated UNORM sprite. Compress highlights
// before square-root encoding so bright prints do not turn white.
vec3 encode_window_print(vec3 radiance) {
    return sqrt(radiance / (1.0 + radiance));
}

vec3 decode_window_print(vec3 encoded) {
    vec3 color = encoded * encoded;
    return color / max(1.0 - color, vec3(0.001));
}
