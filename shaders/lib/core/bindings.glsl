#ifndef KV_BINDINGS
#define KV_BINDINGS

// SSBO binding slots matching bufferObject.0 .. bufferObject.12 in shaders.properties.
#define KV_BIND_CLOUD_STATE  0
// Exposure lives in the first vec4. The persistent optical LUT follows it.
#define KV_BIND_METER        1
#define KV_BIND_OPTICAL_LUT  1
// Wind rows write the scratch buffer in begin1. After begin2 reads it,
// prepare10 can reuse the storage for precipitation columns and slopes.
#define KV_BIND_WIND         2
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
// The deferred lamp queue retires before composite2 clears precipitation.
#define KV_BIND_LAMP_JOBS    12
#define KV_BIND_WEATHER_PX   12

#endif
