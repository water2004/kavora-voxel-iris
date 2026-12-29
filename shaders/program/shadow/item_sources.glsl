#include "/lib/world/item_capture.glsl"
#include "/lib/light/cell_items.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(64, 1, 1);

// One stack may straddle up to eight spatial bins. Compare face centres in
// world units across all touching bins. Vertex indices break ties only
// within a neighbourhood, since different draws can reuse the same ID.
void collect_item(uint index) {
    uint profile = item_samples[index].center.y >> 16u;
    if (profile == 0u) return;
    bool dropped = (profile & dropped_profile) != 0u;
    int mapping = int(profile) & mapping_mask;
    vec3 seed = item_point(item_samples[index].center);
    // Stacked sprites occupy half a block. A carried model has no
    // copies, but its faces can be farther apart at equipment scale.
    float diameter = dropped ? 0.5 : 0.75;
    ivec3 lower = max(ivec3(floor(seed - diameter)), ivec3(0)) / brick_edge;
    ivec3 upper = min(ivec3(floor(seed + diameter)), voxel_extent - 1) / brick_edge;
    vec3 sum = vec3(0.0);
    float count = 0.0;
    for (int y = lower.y; y <= upper.y; ++y)
    for (int z = lower.z; z <= upper.z; ++z)
    for (int x = lower.x; x <= upper.x; ++x) {
        int brick = local_brick_index(brick_edge * ivec3(x, y, z));
        uint link = item_brick_heads[brick];
        while (link != 0u) {
            uint other_index = link - 1u;
            ItemSample other = item_samples[other_index];
            link = other.next_center;
            if ((other.center.y >> 16u) != profile) continue;
            vec3 delta = item_point(other.center) - seed;
            if (dot(delta, delta) > diameter * diameter) continue;
            // A carried model is a single copy. For floor stacks the
            // cell reduction handles duplicates, even in a row of items.
            if (!dropped && other.vertex < item_samples[index].vertex) return;
            sum += delta;
            count += 1.0;
        }
    }

    vec3 position = seed + sum / count;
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
    for (uint i = gl_GlobalInvocationID.x; i < count; i += gl_NumWorkGroups.x * gl_WorkGroupSize.x)
        collect_item(i);
}
