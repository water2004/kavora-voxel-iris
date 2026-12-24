#include "/lib/world/directory.glsl"

// The table lives as long as the atlas. Iris can start drawing a world
// after frame zero, and a newly allocated SSBO has no defined contents.
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(64, 1, 1);

void main() {
    for (uint slot = gl_GlobalInvocationID.x; slot < maskCount; slot += gl_WorkGroupSize.x * gl_NumWorkGroups.x)
        spriteMasks[slot] = uvec4(0u);
}
