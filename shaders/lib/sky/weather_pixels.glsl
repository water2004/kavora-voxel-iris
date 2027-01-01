// Highest area coverage wins. A single word per output pixel survives
// until final, where a bead can refract the resolved scene without
// introducing rain motion into the temporal history.
#include "/lib/core/bindings.glsl"
#include "/lib/sky/lightning.glsl"
layout(std430, binding = KV_BIND_WEATHER_PX) buffer WeatherPixels {
    uint weather_pixels[];
};

const bool show_precipitation = KV_RAIN_OPACITY > 0.0 || KV_SNOW_OPACITY > 0.0 || KV_SPLASHES > 0.0;

bool weather_overlay_active() {
    return (show_precipitation && rainStrength > 0.0) || flash_active();
}

int weather_index(ivec2 pixel) {
    return pixel.y * int(viewWidth) + pixel.x;
}

// Six bits per channel with a square-root transfer. The remaining six
// bits encode a small signed lens offset. Zero means no background tap.
uint encode_precipitation_color(vec3 radiance) {
    // Preserve the hue when a highlight reaches the encoding ceiling.
    vec3 normalized = radiance / max(4.0, peak(radiance));
    uvec3 color = uvec3(round(63.0 * sqrt(max(normalized, vec3(0.0)))));
    return color.r | (color.g << 6u) | (color.b << 12u);
}

const uint lens_mask = 0xfc0000u;
uint rain_lens(vec2 offset) {
    ivec2 quantized = ivec2(round(clamp(offset, -3.0, 3.0)));
    return ((uint(quantized.x) & 7u) << 18u) | ((uint(quantized.y) & 7u) << 21u);
}

// Reuse this address when testing the lens against the opaque foreground.
vec2 lens_offset(uint bits) {
    ivec2 units = ivec2(bitfieldExtract(int(bits), 18, 3), bitfieldExtract(int(bits), 21, 3));
    return vec2(units) * (viewHeight / 540.0);
}

// A luminous arc outranks a drop at the same pixel. Positive float bits
// preserve brightness ordering so intersecting segments never double up.
const uint arc_pixel = 0x80000000u;
const float particle_opacity_levels = 127.0;

uint encode_arc(float intensity) {
    return arc_pixel | floatBitsToUint(intensity);
}

float decode_arc(uint bits) {
    return uintBitsToFloat(bits & ~arc_pixel);
}

uint precipitation_sample(uint payload, float coverage) {
    uint opacity = uint(round(clamp(coverage, 0.0, 1.0) * particle_opacity_levels));
    return opacity == 0u ? 0u : payload | (opacity << 24u);
}

vec3 decode_precipitation_color(uint bits) {
    vec3 color = vec3((uvec3(bits) >> uvec3(0, 6, 12)) & 63u) / 63.0;
    return color * color * 4.0;
}

float precipitation_coverage(uint bits) {
    return float(bits >> 24u) / particle_opacity_levels;
}
