#include "/lib/world/item_capture.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(64, 1, 1);

// Vertex IDs can repeat across draws. A matching diagonal belongs to
// the same face and material. Prefer the nearest match when batched
// models reuse the same range of IDs.
void pair_diagonal(uint index) {
    uint opposite_id = item_samples[index].vertex_id + 2u;
    uint face_key = item_samples[index].face_key;
    uvec2 corner = item_samples[index].corner;
    uint profile = item_profile(corner);
    vec3 start = item_point(corner);
    float nearest_squared = 0.0;
    vec3 center = start;
    uint link = item_vertex_heads[vertex_bin(opposite_id)];
    while (link != 0u) {
        uint candidate = link - 1u;
        link = item_samples[candidate].next_corner;
        if (item_samples[candidate].vertex_id != opposite_id || item_samples[candidate].face_key != face_key)
            continue;
        uvec2 other_corner = item_samples[candidate].corner;
        if (item_profile(other_corner) != profile) continue;
        vec3 diagonal = item_point(other_corner) - start;
        float length_squared = dot(diagonal, diagonal);
        if (length_squared <= 0.0 || (nearest_squared > 0.0 && length_squared >= nearest_squared)) continue;
        nearest_squared = length_squared;
        center = start + 0.5 * diagonal;
    }
    if (nearest_squared == 0.0) return;
    int brick = local_brick_index(ivec3(floor(center)));
    item_samples[index].center = pack_item_point(center, profile);
    item_samples[index].next_center = atomicExchange(item_brick_heads[brick], index + 1u);
}

void main() {
    uint count = min(item_corner_count, uint(item_samples.length()));
    uint stride = gl_NumWorkGroups.x * gl_WorkGroupSize.x;
    for (uint index = gl_GlobalInvocationID.x; index < count; index += stride)
        pair_diagonal(index);
}
