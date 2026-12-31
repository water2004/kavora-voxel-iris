layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(2, 2, 8);

#include "/lib/light/lamp_cache.glsl"
#include "/lib/sky/climate.glsl"

// One point per row and column in each of four interleaved 32-point sets.
// Projected edges repeat these same 129 masks across every lamp and receiver.
void build_prefix(int count) {
    uvec4 length_per_set = (uint(count) + uvec4(3, 2, 1, 0)) >> 2u;
    uvec4 columns = (uvec4(1u) << min(length_per_set, uvec4(31u))) - 1u;
    columns |= uvec4(equal(length_per_set, uvec4(32u))) << 31u;
    column_prefix[count] = columns;

    // Row i maps to the column obtained by reversing its five index bits.
    // Swap bit positions 0 and 4, then 1 and 3, in all 32 indices at once.
    uvec4 rows = columns.ywxz;
    uvec4 swap_pairs = (rows ^ (rows >> 15u)) & 0x0000aaaau;
    rows ^= swap_pairs ^ (swap_pairs << 15u);
    swap_pairs = (rows ^ (rows >> 6u)) & 0x00cc00ccu;
    rows ^= swap_pairs ^ (swap_pairs << 6u);
    rows.zw = (rows.zw << 16u) | (rows.zw >> 16u);
    rows.yw = bitfieldReverse(rows.yw);
    row_prefix[count] = rows;
}

// Mark neighbors of crowded tiles for a continuous transition from
// per-pixel visibility to cached incident energy.
void main() {
    ivec3 tile_origin = receiver_tile_edge * ivec3(gl_GlobalInvocationID.xzy);
    int tile = receiver_tile_index(tile_origin);
    if (tile < column_prefix.length()) build_prefix(tile);
    // All receiver tiles have consumed the previous frame by this pass.
    if (tile_origin == ivec3(0)) {
        previous_lamp_climate = viewer_climate();
        projection_count = 0u;
    }
    uint mask = 0u;
    for (int neighbor_index = 0; neighbor_index < 27; neighbor_index++) {
        ivec3 neighbor_cell = tile_origin + receiver_tile_edge * neighbor_tile_offset(neighbor_index);
        if (!in_voxel_window(neighbor_cell)) continue;
        int neighbor = receiver_tile_index(neighbor_cell);
        if (lamp_tiles[neighbor].source_count > sparse_lamp_capacity / 2) mask |= 1u << neighbor_index;
    }
    lamp_tiles[tile].crowded_neighbors = mask;
}
