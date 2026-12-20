// A single frontmost coverage sample per display pixel. The high byte
// is coverage; the low bytes encode square-root linear RGB.
layout(std430,binding=12) buffer WeatherPixels { uint weatherPixels[]; };
