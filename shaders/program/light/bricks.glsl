#include "/lib/light/lamp_geometry.glsl"
#include "/program/light/build_shapes.glsl"

shared uint emitter_mask[2];
shared uint extended_mask[2];
shared uint occupancy[2];
shared uint flags;

// Direct light depends on the emitter and transmission, not the animated
// albedo or captured skylight. Bounce and history still see every edit.
bool changes_light(uvec2 previous, uvec2 voxel) {
    if ((previous.x >> 18u) != (voxel.x >> 18u)) return true;
    if (voxel.x == 0u) return worldKind(previous) != worldKind(voxel);
    if (((previous.y ^ voxel.y) & model_bits) != 0u) return true;
    int material = cellId(voxel.x);
    return previous.x != voxel.x
           && (material == MAT_TINTED_GLASS || material == MAT_COLORED_WATER
               || (worldEmission(voxel) > 0.0 && useSpriteColour(material)));
}

void main() {
    uint lane = gl_LocalInvocationIndex;
    if (lane < 2u) {
        emitter_mask[lane] = 0u;
        extended_mask[lane] = 0u;
        occupancy[lane] = 0u;
    }
    if (lane == 0u) flags = 0u;
    barrier();

    ivec3 cell = 4 * ivec3(gl_WorkGroupID) + worldOffset4(int(lane));
    uint slot = uint(world_slot_index(cell));
    uint index = previousBase + 2u * slot;
    uvec2 voxel = worldLoad(cell);
    uint kind = worldKind(voxel);
    uint cell_address = shape_cell(cell);
    uint handle = 0u;
    bool shape_changed = false;
    if (detailed_block_shadows) {
        uint signature;
        handle = build_shape(directory[cell_address], voxel, kind, signature);
        uint history = previous_shape + slot;
        shape_changed = directory[history] != signature;
        directory[history] = signature;
    }
    directory[cell_address] = encode_geometry(voxel, kind, handle);
    if (voxel.x != 0u)
        atomicOr(occupancy[lane >> 5u], 1u << (lane & 31u));
    if (indexed_lamp(voxel.x)) {
        uint bit = 1u << (lane & 31u);
        atomicOr(emitter_mask[lane >> 5u], bit);
        BlockLamp lamp = block_lamp(voxel);
        if (extended_share(lamp.level, lamp.shape.radius, lamp.tint) > 0.0)
            atomicOr(extended_mask[lane >> 5u], bit);
    }

    uvec2 previous = directoryPair(index);
    uint cell_flags = kind == KV_WATER ? brick_has_water : voxel.x == 0u ? 0u : brick_has_surface;
    if (frameCounter <= 1 || shape_changed || voxel != previous) {
        cell_flags |= brick_edited;
        if (frameCounter <= 1 || shape_changed || changes_light(previous, voxel)) cell_flags |= brick_light_changed;
    }
    if (cell_flags != 0u) atomicOr(flags, cell_flags);
    directory[index] = voxel.x;
    directory[index + 1u] = voxel.y;
    barrier();

    if (lane == 0u) {
        int brick = brickIndex(cell);
        pointSources[brick] = uvec2(emitter_mask[0], emitter_mask[1]);
        extended_sources[brick] = uvec2(extended_mask[0], extended_mask[1]);
        occupied_cells[brick] = uvec2(occupancy[0], occupancy[1]);
        brick_flags[brick] = flags;
    }
}
