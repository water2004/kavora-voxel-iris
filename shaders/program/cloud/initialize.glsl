#define UPDATE_CLIPMAP
#include "/lib/cloud/state.glsl"
const ivec3 workGroups = ivec3(1, 1, 1);
layout(local_size_x = 1, local_size_y = 1) in;

// The first frame populates both the rolling windows and the weather clock.
void main() {
    cloud_state_valid = 0;
}
