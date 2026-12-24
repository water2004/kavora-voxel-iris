#include "/lib/world/scene.glsl"

shared uint emitter_mask[2];
shared uint shadow_layer[4];
shared uint flags;

// Direct light depends on the emitter and transmission, not the animated
// albedo or captured skylight. Bounce and history still see every edit.
bool changes_light(uvec2 previous, uvec2 voxel) {
    if ((previous.x >> 18u) != (voxel.x >> 18u)) return true;
    if (voxel.x == 0u) return worldKind(previous) != worldKind(voxel);
    if (modelAxes(previous) != modelAxes(voxel)) return true;
    int material = cellId(voxel.x);
    return previous.x != voxel.x
           && (material == MAT_TINTED_GLASS || (worldEmission(voxel) > 0.0 && useSpriteColour(material)));
}

void main() {
    uint lane = gl_LocalInvocationIndex;
    if (lane < 2u) emitter_mask[lane] = 0u;
    if (lane < 4u) shadow_layer[lane] = 0u;
    if (lane == 0u) flags = 0u;
    barrier();

    ivec3 cell = 4 * ivec3(gl_WorkGroupID) + worldOffset4(int(lane));
    uint index = previousBase + 2u * uint(world_slot_index(cell));
    uvec2 voxel = worldLoad(cell);
    uint kind = worldKind(voxel);
    if (worldEmission(voxel) > 0.0 && cellId(voxel.x) != MAT_LAVA)
        atomicOr(emitter_mask[lane >> 5u], 1u << (lane & 31u));
    if (kind != KV_UNKNOWN && kind != KV_AIR && kind != KV_THIN) {
        uint bit = 1u << (lane & 15u);
        atomicOr(shadow_layer[lane >> 4u], kind == KV_SOLID ? bit << 16u : bit);
    }

    uvec2 previous = directoryPair(index);
    uint cell_flags = kind == KV_WATER ? brick_has_water : voxel.x == 0u ? 0u : brick_has_surface;
    if (frameCounter <= 1 || voxel != previous) {
        cell_flags |= brick_edited;
        if (frameCounter <= 1 || changes_light(previous, voxel)) cell_flags |= brick_light_changed;
    }
    if (cell_flags != 0u) atomicOr(flags, cell_flags);
    directory[index] = voxel.x;
    directory[index + 1u] = voxel.y;
    barrier();

    int brick = brickIndex(cell);
    if (lane < 4u) shadow_layers[4 * brick + lane] = shadow_layer[lane];
    if (lane == 0u) {
        pointSources[brick] = uvec2(emitter_mask[0], emitter_mask[1]);
        brick_flags[brick] = flags;
    }
}
