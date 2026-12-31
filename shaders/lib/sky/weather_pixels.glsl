// Highest area coverage wins. A single word per output pixel survives
// until final, where a bead can refract the resolved scene without
// introducing rain motion into the temporal history.
#include "/lib/sky/lightning.glsl"
layout(std430, binding = KV_BIND_WEATHER_PX) buffer WeatherPixels {
    uint weatherPixels[];
};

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

uint precipitation_sample(uint payload, float coverage) {
    uint opacity = uint(round(clamp(coverage, 0.0, 1.0) * 127.0));
    return opacity == 0u ? 0u : payload | (opacity << 24u);
}

vec3 weather_over_scene(uint sample_bits, sampler2D scene, vec2 uv, vec3 background) {
    if (sample_bits == 0u) return background;
    if ((sample_bits & arc_pixel) != 0u) {
        float power = uintBitsToFloat(sample_bits & ~arc_pixel);
        vec3 color = mix(arc_color, vec3(0.95, 0.97, 1.0), smoothstep(0.3, 4.0, power));
        return background + power * color;
    }
    float coverage = float(sample_bits >> 24u) / 127.0;
    vec3 color = vec3((uvec3(sample_bits) >> uvec3(0, 6, 12)) & 63u) / 63.0;
    vec3 light = color * color * 4.0;
    if ((sample_bits & lens_mask) != 0u) {
        vec2 refracted = uv + lens_offset(sample_bits) / displaySize();
        vec3 through = textureLod(scene, clamp(refracted, 0.0, 1.0), 0.0).rgb;
        light = 0.67 * through + light;
    }
    return mix(background, light, coverage);
}
