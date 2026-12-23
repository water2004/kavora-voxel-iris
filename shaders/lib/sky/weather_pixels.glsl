// atomicMax chooses the strongest coverage among depth-tested particles.
// Keep coverage in the high byte so it outranks the square-root RGB payload.
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WEATHER_PX) buffer WeatherPixels {
    uint weatherPixels[];
};

int weather_index(ivec2 pixel) {
    return pixel.y * int(viewWidth) + pixel.x;
}

uint encode_precipitation_color(vec3 radiance) {
    return packUnorm4x8(vec4(sqrt(max(vec3(0.0), radiance * 0.25)), 0.0));
}

uint precipitation_sample(uint encoded_color, float coverage) {
    return encoded_color | (uint(round(clamp(coverage, 0.0, 1.0) * 255.0)) << 24u);
}

vec4 read_precipitation(ivec2 pixel) {
    vec4 encoded = unpackUnorm4x8(weatherPixels[weather_index(pixel)]);
    return vec4(4.0 * encoded.rgb * encoded.rgb, encoded.a);
}
