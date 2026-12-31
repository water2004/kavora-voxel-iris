#ifndef KV_ITEM_CAPTURE
#define KV_ITEM_CAPTURE
#include "/lib/core/bindings.glsl"
#include "/lib/world/directory.glsl"

// Iris has an item type but no instance ID. Shadow vertices contribute
// one diagonal per quad. Shadowcomp pairs its two ends and inserts the
// centre into a spatial bin. Shadowcomp1 reduces faces to emitters.
struct ItemSample {
    uvec2 corner;
    uvec2 center;
    uint vertex_id;
    uint face_key;   // Sprite center and normal disambiguate repeated vertex IDs.
    uint next_corner;
    uint next_center;
};

layout(std430, binding = KV_BIND_ITEM_CAPTURE) buffer ItemCapture {
    uint item_corner_count;
    uint item_vertex_heads[local_brick_count];
    uint item_brick_heads[local_brick_count];
    ItemSample item_samples[];
};

// Links in both tables use index + 1, leaving zero as the end of a list.
// Only even vertex IDs contribute to the diagonal list.
uint vertex_bin(uint vertex_id) {
    return (vertex_id >> 1u) % uint(item_vertex_heads.length());
}

const uint dropped_item_bit = uint(mapping_mask + 1);

uint item_profile(uvec2 point) {
    return point.y >> 16u;
}

// Positions stay relative to the voxel window even at large world
// coordinates. A 16-bit axis resolves at least 1/512 of a block.
uvec2 pack_item_point(vec3 position, uint profile) {
    vec3 unit = position / vec3(voxel_extent);
    return uvec2(packUnorm2x16(unit.xy), uint(round(unit.z * 65535.0)) | (profile << 16u));
}

vec3 item_point(uvec2 point) {
    // UNORM rounds positions just below the far boundary up to 1.
    vec3 unit = vec3(unpackUnorm2x16(point.x), unpackUnorm2x16(point.y).x);
    return min(unit, vec3(65534.0 / 65535.0)) * vec3(voxel_extent);
}
#endif
