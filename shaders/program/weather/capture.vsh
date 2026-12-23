#include "/lib/core/cell.glsl"
#include "/lib/sky/rain_field.glsl"

in vec3 vaPosition;
in vec2 vaUV0;

// Keep the game's roof heights and biome selection, not its coloured
// billboards. Only the left edge of each weather quad is needed.
void main() {
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    int corner = gl_VertexID & 3;
    if (corner == 0) atomicMax(columnRadius, uint(round(vaPosition.y + cameraPositionFract.y)));
    if (corner != 3) return;
    vec2 column_offset = vaPosition.xz + cameraPositionFract.xz - 0.5;
    // The half-width is tangent to the radial vector. A half-integer
    // can occur only on an axis. The centre column has no tangent.
    if (any(isnan(column_offset))) column_offset = vec2(0.0);
    ivec2 weather_cell =
        ivec2(mix(round(column_offset), vec2(0.0), lessThanEqual(abs(column_offset), vec2(0.50001)))) + 16;
    if (any(greaterThanEqual(uvec2(weather_cell), uvec2(32)))) return;
    uint type = vaUV0.x == 0.0 ? 1u : 2u; // Only snow scrolls horizontally.
    uint roof_height = uint(round(vaPosition.y + eyePoint().y));
    atomicMax(columns[weather_cell.y * 32 + weather_cell.x], (roof_height << 2u) | type);
}
