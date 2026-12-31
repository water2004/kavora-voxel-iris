#include "/lib/world/directory.glsl"
#include "/lib/sky/rain_field.glsl"

// Inside the native footprint a missing column really is dry. Outside,
// continue only the type of precipitation along that direction. The roof
// must come from the actual column, never from the edge of the footprint.
WeatherColumn falling_weather(ivec2 cell, int radius) {
    ivec2 camera_cell = ivec2(floor(eye_in_grid().xz));
    ivec2 delta = cell - camera_cell;
    int extent = max(abs(delta.x), abs(delta.y));
    if (extent <= radius) return precipitation_column(cell);
    ivec3 column = ivec3(cell.x, 0, cell.y);
    if (!in_voxel_window(column)) return WeatherColumn(-1, NO_PRECIPITATION);
    ivec2 edge = camera_cell + ivec2(round(vec2(delta) * (float(radius) / float(extent))));
    uint kind = precipitation_column(edge).kind;
    int top = int(weather_roofs[surface_column_index(column)]);
    return WeatherColumn(top, kind);
}
