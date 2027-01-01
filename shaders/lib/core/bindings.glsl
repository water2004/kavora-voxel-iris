#ifndef KV_BINDINGS
#define KV_BINDINGS

// SSBO binding slots matching bufferObject.0 .. bufferObject.12 in shaders.properties.
#define KV_BIND_CLOUD_STATE  0
// Exposure lives in the first vec4. The persistent optical LUT follows it.
#define KV_BIND_METER        1
#define KV_BIND_OPTICAL_LUT  1
// Wind transpose ends in begin2. Shadow entities use the same scratch
// space until prepare, then prepare10 starts the precipitation field.
#define KV_BIND_WIND         2
#define KV_BIND_ITEM_CAPTURE 2
#define KV_BIND_RAIN_FIELD   2
#define KV_BIND_CLIMATE      3
#define KV_BIND_CONVECTION   4
#define KV_BIND_OCCUPANCY    5
// Exclusive by dimension. Overworld cloud distance sweeps use begin9–11.
// The End stores its orbit table here instead.
#define KV_BIND_DIST_SCRATCH 6
#define KV_BIND_ORBITS       6
#define KV_BIND_LIGHT_GRID   7
#define KV_BIND_LAMP_CACHE   8
#define KV_BIND_BRICK_INDEX  9
#define KV_BIND_BODY_NOISE   10
#define KV_BIND_WATER_FOCUS  11
// Precipitation reuses this storage once the deferred lamp queue is retired.
#define KV_BIND_LAMP_JOBS    12
#define KV_BIND_WEATHER_PX   12

#endif
