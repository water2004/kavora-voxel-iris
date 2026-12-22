#include "/lib/light/field.glsl"
shared uint masks[2];
shared uint change;
void main() {
    uint lane = gl_LocalInvocationIndex;
    if (lane<2u) masks[lane] = 0u;
    if (lane == 0u) change = 0u;
    barrier();
    ivec3 p = 4*ivec3(gl_WorkGroupID)+worldOffset4(int(lane));
    uint index = previousBase+2u*uint(lampIndex(p));
    uvec2 v = worldLoad(p);
    if (worldEmission(v) > 0.0 && cellId(v.x) != MAT_LAVA) atomicOr(masks[lane >> 5u], 1u << (lane & 31u));
    if (frameCounter <= 1 || v != directoryPair(index)) atomicOr(change, 1u);
    directory[index] = v.x;
    directory[index+1u] = v.y;
    barrier();
    if (lane == 0u) {
        pointSources[brickIndex(p)] = uvec2(masks[0], masks[1]);
        changes[brickIndex(p)] = change;
    }
}
