#ifndef KV_STORAGE
#define KV_STORAGE
// Point-access intermediates stay in typed storage buffers. Iris reserves
// a limited set of custom image names for filtered and atomic resources.
uvec2 storeHalf4(vec4 v) {return uvec2(packHalf2x16(v.xy), packHalf2x16(v.zw)); }
vec4 loadHalf4(uvec2 v) {return vec4(unpackHalf2x16(v.x), unpackHalf2x16(v.y)); }
int flatten(ivec3 p, ivec2 plane) {return p.x+plane.x*(p.y+plane.y*p.z); }
#endif
