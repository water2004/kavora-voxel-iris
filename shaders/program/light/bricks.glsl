#include "/lib/world/scene.glsl"
#include "/lib/world/directory.glsl"
shared uint masks[2];
shared uint flags;
void main() {
    uint lane = gl_LocalInvocationIndex;
    if (lane < 2u) masks[lane] = 0u;
    if (lane == 0u) flags = 0u;
    barrier();
    ivec3 cell = 4 * ivec3(gl_WorkGroupID) + worldOffset4(int(lane));
    uint index = previousBase + 2u * uint(world_slot_index(cell));
    uvec2 voxel = worldLoad(cell);
    if (worldEmission(voxel) > 0.0 && cellId(voxel.x) != MAT_LAVA) atomicOr(masks[lane >> 5u], 1u << (lane & 31u));
    if (frameCounter <= 1 || voxel != directoryPair(index)) atomicOr(flags, brick_edited);
    if (voxel.x != 0u) atomicOr(flags, brick_occupied);
    directory[index] = voxel.x;
    directory[index + 1u] = voxel.y;
    barrier();
    if (lane == 0u) {
        pointSources[brickIndex(cell)] = uvec2(masks[0], masks[1]);
        brick_flags[brickIndex(cell)] = flags;
    }
}
