// Reuse the item capture buffer after prepare. Column coordinates follow
// the game's 32 by 32 weather lattice, relative to the camera block.
#include "/lib/core/bindings.glsl"
const int WEATHER_WIDTH = 32;
const int WEATHER_COLUMNS = WEATHER_WIDTH * WEATHER_WIDTH;
// A 16-block square stores the slope and its time derivative in two planes.
// The narrowest ring spans five texels even for the smallest drops.
const int RIPPLE_SIDE = 1024;
const float RIPPLE_TEXELS_PER_BLOCK = float(RIPPLE_SIDE) / 16.0;
const int RIPPLE_PLANE = RIPPLE_SIDE * RIPPLE_SIDE;
const uint NO_PRECIPITATION = 0u;
const uint RAIN_COLUMN = 1u;
const uint SNOW_COLUMN = 2u;

struct WeatherColumn {
    int roof_height;
    uint kind;
};

layout(std430, binding = KV_BIND_RAIN_FIELD) buffer RainField {
    uint columns[WEATHER_COLUMNS];
    uint precipitation_radius;
    uint slopes[];
};

// Keep at least half a block of storage beyond the visible disc as the eye moves.
vec2 rain_texel_center(vec2 position, vec2 eye) {
    return (position - (floor(eye) + 0.5)) * RIPPLE_TEXELS_PER_BLOCK + 0.5 * float(RIPPLE_SIDE);
}

const float ripple_slope_scale = 16384.0;
const float ripple_velocity_scale = 1024.0;

// One signed sum in each radix-65536 digit. Add signed x before casting
// to uint, and subtract the recovered low digit before unpacking y.
uint pack_ripple_vector(vec2 slope, float scale) {
    ivec2 quantized_slope = ivec2(round(slope * scale));
    return (uint(quantized_slope.y) << 16u) + uint(quantized_slope.x);
}

vec2 unpack_ripple_vector(uint code) {
    int packed_x = bitfieldExtract(int(code), 0, 16);
    int packed_z = int(code - uint(packed_x)) >> 16;
    return vec2(packed_x, packed_z);
}

int ripple_index(ivec2 column) {
    return column.y * RIPPLE_SIDE + column.x;
}

int weather_column_index(ivec2 offset) {
    return offset.y * WEATHER_WIDTH + offset.x;
}

// The highest roof wins the atomic maximum. Zero denotes no capture.
uint encode_weather_column(uint roof_height, uint kind) {
    return (roof_height << 2u) | kind;
}

WeatherColumn precipitation_column(ivec2 cell) {
    ivec2 offset = cell - ivec2(floor(eye_in_grid().xz)) + WEATHER_WIDTH / 2;
    if (any(greaterThanEqual(uvec2(offset), uvec2(WEATHER_WIDTH)))) return WeatherColumn(-1, NO_PRECIPITATION);
    uint encoded = columns[weather_column_index(offset)];
    if (encoded == 0u) return WeatherColumn(-1, NO_PRECIPITATION);
    return WeatherColumn(int(encoded >> 2u), encoded & 3u);
}
