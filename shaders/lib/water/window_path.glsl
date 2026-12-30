// Composite has consumed the lamp field and opaque material inputs.
// At glass pixels the window pass reuses them until composition:
// 18.rgb = transmission, 18.a = apparent depth for motion.
// 21.rgb = camera light, sky direction or water point, 21.a = distance for fog.
//  2.rgb = sqrt(reflectance), 2.a = endpoint type.
//  1.xy/zw = outgoing direction and water normal at a wet endpoint.
//  4.rgb = print radiance, 4.a = whether the print owns motion.
// The water pass replaces a wet endpoint with its shaded radiance,
// preserving the air distance for fog. At direct water pixels 21 stores
// radiance and an optical motion tag instead.
const int window_surface = 0;
const int window_sky = 1;
const int window_water = 2;
const int window_submerged = 3;
const int window_actor = 4;

struct WindowPath {
    vec3 transmission;
    vec3 reflection;
    vec3 print_light;
    float apparent_distance;
    float air_distance;
    bool on_print;
    int target;
    vec3 endpoint;
    vec3 direction;
    vec3 boundary;
};

WindowPath unobstructed_window(vec3 background, float distance_to_eye) {
    return WindowPath(vec3(1.0), vec3(0.0), vec3(0.0), distance_to_eye, 0.0, false,
                      window_surface, background, vec3(0.0), vec3(0.0));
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
