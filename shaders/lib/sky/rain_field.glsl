// Reuse the item capture buffer after prepare. Column coordinates follow
// the game's 32 by 32 weather lattice, relative to the camera block.
#include "/lib/core/bindings.glsl"
const int WEATHER_WIDTH = 32;
const int WEATHER_COLUMNS = WEATHER_WIDTH * WEATHER_WIDTH;
const uint NO_PRECIPITATION = 0u;
const uint RAIN_COLUMN = 1u;
const uint SNOW_COLUMN = 2u;

struct WeatherColumn {
    int roof_height;
    uint kind;
};

layout(std430, binding = KV_BIND_RAIN_FIELD) buffer RainField {
    uint columns[WEATHER_COLUMNS];
    uint columnRadius;
    uint slopes[];
};

// Keep at least half a block of storage beyond the visible disc as the eye moves.
vec2 rain_texel_center(vec2 position, vec2 eye) {
    return (position - (floor(eye) + 0.5)) * 32.0 + 256.0;
}

int slopeIndex(ivec2 column) {
    return column.y * 512 + column.x;
}

int weather_column_index(ivec2 offset) {
    return offset.y * WEATHER_WIDTH + offset.x;
}

// The highest roof wins the atomic maximum. Zero denotes no capture.
uint encode_weather_column(uint roof_height, uint kind) {
    return (roof_height << 2u) | kind;
}

WeatherColumn precipitationAt(ivec2 cell) {
    ivec2 offset = cell - ivec2(floor(eye_in_grid().xz)) + WEATHER_WIDTH / 2;
    if (any(greaterThanEqual(uvec2(offset), uvec2(WEATHER_WIDTH)))) return WeatherColumn(-1, NO_PRECIPITATION);
    uint encoded = columns[weather_column_index(offset)];
    if (encoded == 0u) return WeatherColumn(-1, NO_PRECIPITATION);
    return WeatherColumn(int(encoded >> 2u), encoded & 3u);
}
