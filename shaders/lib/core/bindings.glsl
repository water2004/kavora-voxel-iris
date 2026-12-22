#ifndef KV_BINDINGS
#define KV_BINDINGS

// SSBO binding slots matching bufferObject.0 .. bufferObject.12 in shaders.properties.
#define KV_BIND_CLOUD_STATE  0
#define KV_BIND_METER        1
#define KV_BIND_OPTICAL_LUT  1
#define KV_BIND_WIND         2
#define KV_BIND_RAIN_FIELD   2
#define KV_BIND_CLIMATE      3
#define KV_BIND_CONVECTION   4
#define KV_BIND_OCCUPANCY    5
#define KV_BIND_DIST_SCRATCH 6
#define KV_BIND_ORBITS       6
#define KV_BIND_LIGHT_GRID   7
#define KV_BIND_LAMP_CACHE   8
#define KV_BIND_BRICK_INDEX  9
#define KV_BIND_BODY_NOISE   10
#define KV_BIND_WATER_FOCUS  11
#define KV_BIND_WEATHER_PX   12

#endif
