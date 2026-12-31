#include "/lib/world/scene.glsl"
#include "/lib/sky/rain_field.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(128, 128, 1);
void main() {
    if (rainStrength <= 0.0) return;
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    int slope_index = ripple_index(pixel);
    if (KV_RIPPLES > 0.0) slopes[slope_index] = slopes[slope_index + RIPPLE_PLANE] = 0u;
    if (slope_index < WEATHER_COLUMNS) columns[slope_index] = 0u;
    if (slope_index == 0) precipitation_radius = 0u;
}
