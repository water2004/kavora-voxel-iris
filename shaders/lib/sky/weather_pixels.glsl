// A single frontmost coverage sample per display pixel. The high byte
// is coverage; the low bytes encode square-root linear RGB.
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_WEATHER_PX) buffer WeatherPixels {
    uint weatherPixels[];
};
