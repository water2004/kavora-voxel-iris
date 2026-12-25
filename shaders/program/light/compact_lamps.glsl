#include "/lib/world/directory.glsl"
layout(local_size_x = 256) in;
const ivec3 workGroups = ivec3(1, 1, 1);

// Stable ranks matter when an emitter is sampled from a world-space
// receiver. An atomic append would reshuffle the population every frame.
// Each lane owns one consecutive range and publishes its exclusive offset.
shared uint offsets[256];

void main() {
    int lane = int(gl_LocalInvocationIndex);
    // One bit per brick in the lane's range of the 32 x 16 x 32 grid.
    const int span = local_brick_count / 256;
    uint count = 0u;
    uvec2 occupied = uvec2(0);
    for (int index = 0; index < span; ++index) {
        uvec2 sources = pointSources[lane * span + index];
        if (sources == uvec2(0)) continue;
        occupied[index >> 5] |= 1u << (index & 31);
        ++count;
    }
    offsets[lane] = count;
    barrier();
    for (int stride = 1; stride < 256; stride *= 2) {
        uint left = lane >= stride ? offsets[lane - stride] : 0u;
        barrier();
        offsets[lane] += left;
        barrier();
    }
    if (lane == 255) lit_brick_count = offsets[lane];
    uint rank = offsets[lane] - count;
    while (occupied != uvec2(0))
        lit_bricks[rank++] = uint(lane * span + worldTakeBit(occupied));
}
