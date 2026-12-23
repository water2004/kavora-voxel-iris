#include "/lib/water/caustic.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(16, 16, 8);
void main() {
    ivec3 output_cell = ivec3(gl_GlobalInvocationID);
    // The projected source broadens with travel. A compact isotropic
    // footprint also rejects phase aliasing from the finite packet grid.
    float filter_radius = 0.045 + 0.017 * float(output_cell.z);
    float neighbor = 0.0;
    for (int sample_index = 0; sample_index < 4; sample_index++) {
        ivec2 sample_offset = (sample_index < 2 ? ivec2(1, 0) : ivec2(0, 1)) * ((sample_index & 1) * 2 - 1);
        neighbor += float(packets[focusIndex(ivec3(output_cell.xy + sample_offset, output_cell.z))]);
    }
    float energy = (1.0 - 4.0 * filter_radius) * float(packets[focusIndex(output_cell)]) + filter_radius * neighbor;
    storeFocus(focusIndex(output_cell), energy / (4.0 * FOCUS_SCALE));
}
