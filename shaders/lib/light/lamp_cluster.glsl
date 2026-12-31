#ifndef KV_LAMP_CLUSTER
#define KV_LAMP_CLUSTER
#include "/lib/light/probe_grid.glsl"
#include "/lib/light/lamp_cache.glsl"

// Visibility and source positions share the ordinal from next_lamp.
// Three lobe pairs each carry two spare bytes, one for each kind of proof.
// No bit means unknown: run visibility at the pixel even beyond this range.
const int beams_per_axis = 8;
const int beam_payload_shift = 32 - beams_per_axis;

uint beam_bit(int ordinal) {
    return ordinal < 3 * beams_per_axis ? 1u << ordinal : 0u;
}

struct BeamMasks {
    uint clear_path;
    uint opaque;
};

uvec2 beam_payload(BeamMasks masks, int axis) {
    return (uvec2(masks.clear_path, masks.opaque) >> (beams_per_axis * axis)) << beam_payload_shift;
}

BeamMasks read_beam_masks(int probe_index, bool dense) {
    int first_lobe = 3 * probe_index;
    uvec2 paths = filtered_lobe_pair(first_lobe) >> beam_payload_shift;
    if (dense || sparse_lamp_capacity > beams_per_axis) {
        paths |= ((filtered_lobe_pair(first_lobe + 1) >> beam_payload_shift) << beams_per_axis)
                 | ((filtered_lobe_pair(first_lobe + 2) >> beam_payload_shift) << (2 * beams_per_axis));
    }
    return BeamMasks(paths.x, paths.y);
}

// Reuse the beam walk across pixels in a receiver cell. One bit per
// emitter in the same order as the beam masks. An incomplete cluster
// always uses the full brick walk, even in a scene of all emitters.
const float minimum_lamp_cosine = 0.001;
const int cluster_capacity = 64;
const int first_footprint_mask = 1 + 6; // all directions, then the six axial half-spaces
const int cluster_masks = first_footprint_mask + 8;
const int cluster_pairs = cluster_masks + cluster_capacity / 4;

int cluster_base(int probe_index) {
    return direct_probe_base + probe_count + cluster_pairs * probe_index;
}

// The first mask is also the validity marker. Clear it before any early
// return, including solid receivers and overflow of the source list.
void invalidate_cluster(int address) {
    probe_data[address] = uvec2(0u);
}

int half_space_mask(int axis, bool negative) {
    return 1 + 2 * axis + int(negative);
}

// surface_probe_grid shifts the biased receiver by -0.5 plus a
// normal offset shorter than half a block. Each coordinate of the
// probe base is therefore receiver - 1 or receiver.
int footprint_mask(ivec3 receiver, ivec3 base) {
    ivec3 corner = base - receiver + 1;
    return first_footprint_mask + corner.x + 2 * corner.y + 4 * corner.z;
}

// Four 16-bit source records per uvec2, after the selection masks.
int cluster_record(int address, int ordinal) {
    return address + cluster_masks + ordinal / 4;
}

// A dense query spans at most four source bricks per axis. Offsets
// from the tile's apron fit exactly in one nibble per coordinate.
uint cluster_offset(ivec3 receiver, ivec3 lamp) {
    ivec3 offset = lamp - near_list_origin(receiver);
    return uint(offset.x | (offset.y << 4) | (offset.z << 8));
}

// Bin only source identities. Receiver-specific BRDF, falloff, and
// visibility still use the exact emitter coordinates at the pixel.
void bin_lamp(int address, int ordinal, ivec3 receiver, ivec3 lamp, float outer_squared,
              inout uvec2 slots, inout uvec2 selection_masks[cluster_masks]) {
    int component = (ordinal >> 1) & 1;
    uint offset = cluster_offset(receiver, lamp);
    if ((ordinal & 1) == 0) slots[component] = offset;
    else slots[component] |= offset << 16u;
    if ((ordinal & 3) == 3) probe_data[cluster_record(address, ordinal)] = slots;

    uvec2 bit = uvec2(ordinal < 32, ordinal >= 32) << (ordinal & 31);
    // Test the nearest lattice point in each interpolation cube. Beyond
    // the outer radius all eight detail_fraction weights are zero.
    vec3 delta = vec3(lamp - receiver);
    for (int corner = 0; corner < 8; ++corner) {
        vec3 cube_center = vec3((ivec3(corner) >> ivec3(0, 1, 2)) & 1) - 0.5;
        vec3 nearest = abs(delta - cube_center) - 0.5;
        if (dot(nearest, nearest) < outer_squared) selection_masks[first_footprint_mask + corner] |= bit;
    }
    selection_masks[0] |= bit;
    for (int axis = 0; axis < 3; ++axis) {
        if (lamp[axis] >= receiver[axis]) selection_masks[half_space_mask(axis, false)] |= bit;
        if (lamp[axis] <= receiver[axis]) selection_masks[half_space_mask(axis, true)] |= bit;
    }
}

// Call only after the entire list fits. The final partial record has no
// mask bits for its unused slots, so they never become source coordinates.
void publish_cluster(int address, int count, uvec2 slots, uvec2 selection_masks[cluster_masks]) {
    if ((count & 3) != 0) probe_data[cluster_record(address, count - 1)] = slots;
    for (int mask = 0; mask < cluster_masks; ++mask) probe_data[address + mask] = selection_masks[mask];
}

ivec3 cluster_source(int address, ivec3 receiver, int ordinal) {
    uint pair = probe_data[cluster_record(address, ordinal)][(ordinal >> 1) & 1];
    uint offset = pair >> ((ordinal & 1) * 16);
    return near_list_origin(receiver) + ivec3((uvec3(offset) >> uvec3(0, 4, 8)) & 15u);
}

// The residual component bounds every positive cosine for a light
// behind this axis. For sloped faces use the full list.
uvec2 cluster_mask(int address, vec3 normal, uvec2 all_lamps) {
    vec3 axes = abs(normal);
    int axis = axes.x > axes.y ? 0 : 1;
    if (axes.z > axes[axis]) axis = 2;
    axes[axis] = 0.0;
    if (dot(axes, axes) >= minimum_lamp_cosine * minimum_lamp_cosine) return all_lamps;
    return probe_data[address + half_space_mask(axis, normal[axis] < 0.0)];
}

// A valid cluster with no lamps facing the surface is different from
// a missing one. Only a missing cluster needs the original cell walk.
struct LampCandidates {
    LampCursor cursor;
    BeamMasks visibility;
    int cluster;
    uvec2 remaining;
};

bool select_lamps(vec3 position, vec3 normal, ivec3 probe_base, out LampCandidates selection) {
    int tile = receiver_tile_index(position);
    int count = int(lamp_tiles[tile].source_count);
    if (count == 0) return false;

    ivec3 receiver = ivec3(floor(position));
    selection.cursor = begin_lamps(receiver, tile, count);
    selection.visibility = BeamMasks(0u, 0u);
    selection.cluster = -1;
    selection.remaining = uvec2(0);
    ivec3 probe_cell = receiver - probe_grid_origin();
    if (in_probe_grid(probe_cell)) {
        int index = probe_grid_index(probe_cell);
        bool dense = count > sparse_lamp_capacity;
        selection.visibility = read_beam_masks(index, dense);
        if (!dense) return true;

        int address = cluster_base(index);
        uvec2 all_sources = probe_data[address];
        if ((all_sources.x | all_sources.y) != 0u) {
            selection.cluster = address;
            selection.remaining = cluster_mask(address, normal, all_sources);
            selection.remaining &= probe_data[address + footprint_mask(receiver, probe_base)];
            selection.remaining.x &= ~selection.visibility.opaque;
            return (selection.remaining.x | selection.remaining.y) != 0u;
        }
    }

    // Narrow the brick walk to the pixel's eight probes only when
    // there are no beam ordinals from the whole cell to preserve.
    if ((selection.visibility.clear_path | selection.visibility.opaque) == 0u) {
        selection.cursor.probe_center = vec3(probe_base) + 0.5;
        selection.cursor.probe_half_span = 0.5;
    }
    return true;
}

// The cluster already excludes blocked lamps. The tile walk must consume
// their ordinals too, or subsequent lamps would read the wrong visibility.
bool next_candidate(inout LampCandidates selection, out ivec3 cell, out bool clear_path) {
    int ordinal;
    if (selection.cluster < 0) {
        do {
            if (!next_lamp(selection.cursor, cell, ordinal)) return false;
        } while ((selection.visibility.opaque & beam_bit(ordinal)) != 0u);
    } else {
        if ((selection.remaining.x | selection.remaining.y) == 0u) return false;
        ordinal = take_first_bit(selection.remaining);
        cell = cluster_source(selection.cluster, selection.cursor.receiver, ordinal);
    }
    clear_path = (selection.visibility.clear_path & beam_bit(ordinal)) != 0u;
    return true;
}
#endif
