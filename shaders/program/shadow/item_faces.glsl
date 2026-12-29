#include "/lib/world/item_capture.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(64, 1, 1);

// Vertex IDs can repeat across draws. A matching diagonal belongs to
// the same face and material. Prefer the nearest match when batched
// models reuse the same range of IDs.
void pair_diagonal(uint index) {
    uint opposite = item_samples[index].vertex + 2u;
    uint profile = item_samples[index].corner.y >> 16u;
    vec3 first = item_point(item_samples[index].corner);
    float nearest = 0.0;
    vec3 center = first;
    uint link = item_vertex_heads[vertex_bin(opposite)];
    while (link != 0u) {
        uint other = link - 1u;
        link = item_samples[other].next_corner;
        if (item_samples[other].vertex != opposite || item_samples[other].face != item_samples[index].face
            || (item_samples[other].corner.y >> 16u) != profile) continue;
        vec3 diagonal = item_point(item_samples[other].corner) - first;
        float squared = dot(diagonal, diagonal);
        if (squared <= 0.0 || (nearest > 0.0 && squared >= nearest)) continue;
        nearest = squared;
        center = first + 0.5 * diagonal;
    }
    if (nearest == 0.0) return;
    int brick = local_brick_index(ivec3(floor(center)));
    item_samples[index].center = pack_item_point(center, profile);
    item_samples[index].next_center = atomicExchange(item_brick_heads[brick], index + 1u);
}

void main() {
    uint count = min(item_corner_count, uint(item_samples.length()));
    for (uint i = gl_GlobalInvocationID.x; i < count; i += gl_NumWorkGroups.x * gl_WorkGroupSize.x)
        pair_diagonal(i);
}
