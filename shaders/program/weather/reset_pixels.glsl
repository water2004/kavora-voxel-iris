#include "/lib/core/view.glsl"
#include "/lib/sky/weather_pixels.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    if (rainStrength > 0.0 && all(lessThan(output_pixel, ivec2(viewWidth, viewHeight))))
        weatherPixels[output_pixel.y * int(viewWidth) + output_pixel.x] = 0u;
}
