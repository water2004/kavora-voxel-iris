#ifndef KV_STORAGE
#define KV_STORAGE
// Point-access intermediates stay in typed storage buffers. Iris reserves
// a limited set of custom image names for filtered and atomic resources.
uvec2 pack_half4(vec4 values) {
    return uvec2(packHalf2x16(values.xy), packHalf2x16(values.zw));
}

vec4 unpack_half4(uvec2 values) {
    return vec4(unpackHalf2x16(values.x), unpackHalf2x16(values.y));
}

int flatten(ivec3 cell, ivec2 plane) {
    return cell.x + plane.x * (cell.y + plane.y * cell.z);
}
#endif
