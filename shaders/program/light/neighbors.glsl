#include "/lib/light/lamp_cache.glsl"
#include "/lib/sky/climate.glsl"
// Mark neighbors of crowded tiles for a continuous transition from
// per-pixel visibility to cached incident energy.
void main() {
    ivec3 base = 8 * ivec3(gl_GlobalInvocationID.xzy);
    // All receiver tiles have consumed the previous frame by this pass.
    if (base == ivec3(0)) {
        previous_lamp_climate = viewerClimate();
        projection_count = 0u;
    }
    uint mask = 0u;
    for (int neighbor_index = 0; neighbor_index < 27; neighbor_index++) {
        ivec3 neighbor_cell =
            base + 8 * (ivec3(neighbor_index % 3, neighbor_index / 9, (neighbor_index / 3) % 3) - 1);
        if (!worldContains(neighbor_cell)) continue;
        if (lights[TILE_WORDS * receiverTile(neighbor_cell)] > DETAIL_LIMIT / 2) mask |= 1u << neighbor_index;
    }
    lights[TILE_WORDS * receiverTile(base) + 1] = mask;
}
