// Each sample represents a direction and its antipode. Adjacent cells
// rotate the same rings, anchored in world space as the window scrolls.
const int probe_pair_count = KV_GI_RAYS / 2;
const int probe_orientation_count = 8;
// The End reserves six axial lobes, the mean sky and the key light
// before the table of gradients projected onto these direction pairs.
const int sky_gradient_base = 8;

int probe_orientation(ivec3 world_cell) {
    return (world_cell.x + 3 * world_cell.y + 5 * world_cell.z) & (probe_orientation_count - 1);
}

vec3 probe_pair_direction(int orientation, int pair_index) {
    int ring = pair_index / 4;
    int quadrant = pair_index % 4;
    float height = (float(ring) + 0.32 + 0.36 * float(orientation & 1)) / float(probe_pair_count / 4);
    float azimuth = 0.28 + float(orientation) * 0.589049 + float(ring) * 2.40 + float(quadrant) * 1.5707963;
    float horizontal = sqrt(1.0 - height * height);
    return vec3(cos(azimuth) * horizontal, height, sin(azimuth) * horizontal);
}
