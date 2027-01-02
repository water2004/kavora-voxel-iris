layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(32, 16, 32);

#include "/lib/world/scene.glsl"
#include "/lib/light/prepared_lamp.glsl"
#include "/program/light/build_shapes.glsl"
#include "/lib/light/cell_items.glsl"
#include "/lib/light/painted_lamp.glsl"

layout(r32ui) uniform uimage3D shapeOut;

shared uint emitter_mask[2];
shared uint extended_mask[2];
shared uint surface_mask[2];
shared uint water_mask[2];
shared uint brick_changes;

// Direct light depends on the emitter and transmission, not the animated
// albedo or captured skylight. Bounce and history still see every edit.
bool changes_light_transport(uvec2 previous, uvec2 voxel) {
    if ((previous.x >> cell_rgb_bits) != (voxel.x >> cell_rgb_bits)) return true;
    if (voxel.x == 0u) return voxel_kind(previous) != voxel_kind(voxel);
    if (((previous.y ^ voxel.y) & model_bits) != 0u) return true;
    int material = cell_material(voxel.x);
    return previous.x != voxel.x
           && (material == MAT_TINTED_GLASS || material == MAT_COLORED_WATER
               || (cell_light_fraction(voxel.x) > 0.0 && uses_sprite_tint(material)));
}

// The shadow pass left a linked list in the cell slot. Finish consuming
// that list before publishing geometry for all subsequent ray queries.
// The signature tracks shape edits independently of the pool address.
bool publish_geometry(ivec3 cell, uint slot, uvec2 voxel, uint kind, uint lane) {
    uint cell_address = cell_geometry_address(cell);
    uint handle = 0u;
    bool shape_changed = false;
    if (detailed_block_shadows) {
        uint signature;
        handle = build_shape(directory[cell_address], voxel, kind, signature);
        uint history = previous_shape_base + slot;
        shape_changed = directory[history] != signature;
        directory[history] = signature;
    }
    directory[cell_address] = encode_geometry(voxel, kind, handle);
    if (kind == KV_WATER || kind == KV_SOLID)
        atomicOr(column_surfaces[surface_column_index(cell)][cell.y >> 5], 1u << (cell.y & 31));
    if (is_overworld && rainStrength > 0.0 && kind != KV_AIR && kind != KV_UNKNOWN && kind != KV_THIN)
        atomicMax(weather_roofs[surface_column_index(cell)], uint(cell.y + 1));
    if (kind == KV_WATER)
        atomicOr(water_mask[lane >> 5u], 1u << (lane & 31u));
    else if (voxel.x != 0u)
        atomicOr(surface_mask[lane >> 5u], 1u << (lane & 31u));
    return shape_changed;
}

// Emitters share the cell index with geometry but have independent
// lifetimes. A moving item invalidates lighting without editing terrain.
bool publish_lamp(ivec3 cell, uint slot, uvec2 voxel, uint kind, uint lane) {
    // A floor item supplies a lamp, never geometry. A placed emitter
    // keeps its own aperture, even if an item lands in the same cell.
    bool placed = indexed_lamp(voxel.x);
    uint item = 0u;
    bool item_changed = false;
    if (KV_ITEM_LIGHTS > 0.0) {
        uint address = item_light_base + slot;
        if (!placed && kind != KV_SOLID) item = lamp_data[address].x;
        item_changed = item != lamp_data[address].y;
        if (item_changed) lamp_data[address].y = item;
    }
    bool aperture_changed = false;
    if (placed || item != 0u) {
        uint bit = 1u << (lane & 31u);
        atomicOr(emitter_mask[lane >> 5u], bit);
        BlockLamp source = placed ? block_lamp(voxel) : item_lamp(item);
        if (placed && !is_foliage(cell_material(voxel.x)) && !is_coral(cell_material(voxel.x)))
            source.shape = painted_aperture(cell, voxel.y, source.shape);
        if (prepare_lamp(cell, source, aperture_changed) > 0.0)
            atomicOr(extended_mask[lane >> 5u], bit);
    }
    return item_changed || aperture_changed;
}

void main() {
    uint lane = gl_LocalInvocationIndex;
    if (lane < 2u) {
        emitter_mask[lane] = 0u;
        extended_mask[lane] = 0u;
        surface_mask[lane] = 0u;
        water_mask[lane] = 0u;
    }
    if (lane == 0u) brick_changes = 0u;
    barrier();

    ivec3 cell = brick_edge * ivec3(gl_WorkGroupID) + brick_offset_from_bit(int(lane));
    uint slot = uint(world_slot_index(cell));
    // One invocation owns this cell. Publish the completed bounds before
    // ray queries, probe lighting and edit tracking consume the same model.
    uint captured = imageLoad(shapeOut, cell).r;
    uint bounds = complete_model_bounds(cell, captured);
    if (bounds != captured) imageStore(shapeOut, cell, uvec4(bounds));
    uvec2 voxel = uvec2(texelFetch(voxelScene, cell, 0).r, bounds);
    uint kind = voxel_kind(voxel);
    bool shape_changed = publish_geometry(cell, slot, voxel, kind, lane);
    bool lamp_changed = publish_lamp(cell, slot, voxel, kind, lane);

    uint index = previous_cell_base + 2u * slot;
    uvec2 previous = directory_pair(index);
    uint cell_flags = lamp_changed ? brick_light_changed : 0u;
    if (frameCounter <= 1 || shape_changed || voxel != previous) {
        cell_flags |= brick_edited;
        if (frameCounter <= 1 || shape_changed || changes_light_transport(previous, voxel)) cell_flags |= brick_light_changed;
    }
    if (cell_flags != 0u) atomicOr(brick_changes, cell_flags);
    directory[index] = voxel.x;
    directory[index + 1u] = voxel.y;
    barrier();

    if (lane == 0u) {
        int brick = local_brick_index(cell);
        local_sources[brick] = uvec2(emitter_mask[0], emitter_mask[1]);
        extended_sources[brick] = uvec2(extended_mask[0], extended_mask[1]);
        uvec2 surfaces = uvec2(surface_mask[0], surface_mask[1]);
        optical_surfaces[brick] = surfaces;
        optical_boundaries[brick] = surfaces | uvec2(water_mask[0], water_mask[1]);
        brick_flags[brick] = brick_changes;
    }
}
