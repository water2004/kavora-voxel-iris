// Horizontal wind carrying the liquid clouds, in metres per second.
const vec2 CLOUD_WIND = vec2(9.3969262, 3.4202014);

// The high cloud pattern moves in its own rotated coordinates. Convert
// its velocity back to world XZ for both temporal history lookups.
const mat2 ICE_AXES = mat2(0.8, -0.6, 0.6, 0.8);
const vec2 ICE_WIND = vec2(31.0, -2.0);
const vec2 ICE_REGION_WIND = vec2(18.0, 3.0);
const int ICE_PATTERN_PERIOD = 49152;
const int ICE_REGION_PERIOD = 131072;
