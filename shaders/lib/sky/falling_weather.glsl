#include "/lib/world/directory.glsl"
#include "/lib/sky/rain_field.glsl"

// Iris reports NONE, RAIN and SNOW with the same codes as WeatherColumn.
uniform int biome_precipitation;

// Vanilla omits a weather quad when a roof reaches the top of its
// capture volume. That omission says nothing about the biome beyond it.
// Keep a dry edge dry unless we can identify such a roof.
uint edge_climate(ivec2 edge, int capture_top) {
    uint kind = precipitation_column(edge).kind;
    if (kind != NO_PRECIPITATION) return kind;
    int roof = int(weather_roofs[surface_column_index(ivec3(edge.x, 0, edge.y))]);
    return roof >= capture_top ? uint(biome_precipitation) : NO_PRECIPITATION;
}

// Never extend a roof along the view ray. Beyond the native footprint
// each particle stops at the roof of its own world column.
WeatherColumn falling_weather(ivec2 cell, int radius) {
    ivec2 camera_cell = ivec2(floor(eye_in_grid().xz));
    ivec2 delta = cell - camera_cell;
    int extent = max(abs(delta.x), abs(delta.y));
    if (extent <= radius) return precipitation_column(cell);
    ivec3 column = ivec3(cell.x, 0, cell.y);
    if (!in_voxel_window(column)) return WeatherColumn(-1, NO_PRECIPITATION);
    ivec2 edge = camera_cell + ivec2(round(vec2(delta) * (float(radius) / float(extent))));
    uint kind = edge_climate(edge, int(floor(eye_in_grid().y)) + radius);
    int top = int(weather_roofs[surface_column_index(column)]);
    return WeatherColumn(top, kind);
}
