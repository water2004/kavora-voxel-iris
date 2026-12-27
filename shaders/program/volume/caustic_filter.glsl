#include "/lib/water/caustic.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(16, 16, 8);

void main() {
    ivec3 texel = ivec3(gl_GlobalInvocationID);
    int center_index = caustic_index(texel);
    // The projected source broadens with depth. Keep the filter in this
    // plane so the lookup can interpolate along the refracted light ray.
    float neighbor_weight = 0.045 + 0.017 * float(texel.z);
    const ivec2 offsets[4] = ivec2[4](ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1));
    float neighbor_energy = 0.0;
    for (int tap = 0; tap < 4; tap++) {
        ivec3 neighbor = ivec3(texel.xy + offsets[tap], texel.z);
        neighbor_energy += float(caustic_data[caustic_index(neighbor)]);
    }
    float center_energy = float(caustic_data[center_index]);
    float energy = (1.0 - 4.0 * neighbor_weight) * center_energy + neighbor_weight * neighbor_energy;
    store_filtered_caustic(center_index, energy / uniform_texel_energy);
}
