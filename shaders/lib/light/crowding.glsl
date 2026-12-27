// Fade only the outer part of each light before crossing a crowded tile.
// Close emitters keep the same receiver-space evaluation at every density.
float crowding_weight(int tile, vec3 receiver_position) {
    const float budget = float(sparse_lamp_capacity);
    uint mask = lamp_tiles[tile].crowded_neighbors;
    if (mask == 0u) return 0.0;
    const float tile_size = float(receiver_tile_edge);
    vec3 tile_offset = (fract(receiver_position / tile_size) - 0.5) * tile_size;
    float weight = 0.0;
    while (mask != 0u) {
        int neighbor_index = findLSB(mask);
        mask &= mask - 1u;
        vec3 neighbor_offset = tile_size * vec3(neighbor_tile_offset(neighbor_index));
        vec3 distance_to_tile = max(abs(tile_offset - neighbor_offset) - 0.5 * tile_size, vec3(0.0));
        float distance_squared = dot(distance_to_tile, distance_to_tile);
        if (distance_squared >= 25.0) continue;
        int other = receiver_tile_index(receiver_position + neighbor_offset);
        float density = smoothstep(0.5 * budget, budget + 1.0, float(lamp_tiles[other].source_count));
        weight = max(weight, density * (1.0 - smoothstep(0.0, 25.0, distance_squared)));
    }
    return weight;
}

float isolated_share(int tile, vec3 receiver) {
    if (lamp_tiles[tile].source_count > sparse_lamp_capacity) return 0.0;
    float full_halo = voxel_support(receiver - eye_in_grid(), LAMP_RADIUS);
    return full_halo * (1.0 - crowding_weight(tile, receiver));
}
