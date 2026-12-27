#include "/lib/water/caustic.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(16, 16, 8);

void main() {
    caustic_data[caustic_index(ivec3(gl_GlobalInvocationID))] = 0u;
}
