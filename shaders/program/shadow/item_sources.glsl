#include "/lib/world/item_capture.glsl"
#include "/lib/light/cell_items.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(64, 1, 1);

// One stack may straddle up to eight spatial bins. Compare face centres in
// world units across all touching bins. Vertex indices break ties only
// within a neighbourhood, since different draws can reuse the same ID.
void collect_item(uint index) {
    uvec2 face_center = item_samples[index].center;
    uint profile = item_profile(face_center);
    if (profile == 0u) return;
    bool dropped = (profile & dropped_item_bit) != 0u;
    int mapping = int(profile) & mapping_mask;
    vec3 seed = item_point(face_center);
    uint vertex_id = item_samples[index].vertex_id;
    // Stacked sprites occupy half a block. A carried model has no
    // copies, but its faces can be farther apart at equipment scale.
    float search_radius = dropped ? 0.5 : 0.75;
    ivec3 lower = max(ivec3(floor(seed - search_radius)), ivec3(0)) / brick_edge;
    ivec3 upper = min(ivec3(floor(seed + search_radius)), voxel_extent - 1) / brick_edge;
    vec3 offset_sum = vec3(0.0);
    float face_count = 0.0;
    for (int y = lower.y; y <= upper.y; ++y)
    for (int z = lower.z; z <= upper.z; ++z)
    for (int x = lower.x; x <= upper.x; ++x) {
        int brick = local_brick_index(brick_edge * ivec3(x, y, z));
        uint link = item_brick_heads[brick];
        while (link != 0u) {
            uint other_index = link - 1u;
            link = item_samples[other_index].next_center;
            uvec2 other_center = item_samples[other_index].center;
            if (item_profile(other_center) != profile) continue;
            vec3 delta = item_point(other_center) - seed;
            if (dot(delta, delta) > search_radius * search_radius) continue;
            // A carried model is a single copy. For floor stacks the
            // cell reduction handles duplicates, even in a row of items.
            if (!dropped && item_samples[other_index].vertex_id < vertex_id) return;
            offset_sum += delta;
            face_count += 1.0;
        }
    }

    vec3 position = seed + offset_sum / face_count;
    // Ignore vertical bob and round only to the precision of a stored offset.
    if (dropped) position.y = floor(position.y) + 0.375;
    position = floor(position * 16.0 + 0.5) / 16.0;
    ivec3 cell = ivec3(floor(position));
    if (!in_voxel_window(cell)) return;
    int address = item_light_base + world_slot_index(cell);
    uint emitter = pack_item_lamp(mapping, dropped, fract(position));
    if (dropped) emitter = stable_drop(emitter, lamp_data[address].y);
    atomicMax(lamp_data[address].x, emitter);
}

void main() {
    uint count = min(item_corner_count, uint(item_samples.length()));
    uint stride = gl_NumWorkGroups.x * gl_WorkGroupSize.x;
    for (uint index = gl_GlobalInvocationID.x; index < count; index += stride)
        collect_item(index);
}
