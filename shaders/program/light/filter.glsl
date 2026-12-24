#include "/lib/light/field.glsl"
#include "/program/light/beam_visibility.glsl"

// Share the angular integration between face-connected samples in the same
// medium. Do not cross a wall or a colored pane to find a brighter estimate.
void main() {
    ivec3 probe_cell = probe_coordinates(gl_GlobalInvocationID.xy);
    ivec3 cell = gridBase() + probe_cell;
    int probe_index = gridIndex(probe_cell);
    int output_lobe = 3 * probe_index;
    // A skipped probe must never expose a list from the previous grid origin.
    int list_base = lamp_list_base(probe_index);
    probeData[list_base].x = 0u;
    uvec2 center_voxel = worldLoad(cell);
    uint center_kind = worldKind(center_voxel);
    if (center_kind == KV_UNKNOWN || center_kind == KV_SOLID) {
        probeData[output_lobe] = probeData[output_lobe + 1] = probeData[output_lobe + 2] = uvec2(0);
        return;
    }
    int center_lobe = 3 * draftIndex(cell);
    mat3 positive_face_irradiance, negative_face_irradiance;
    float total_weight = 2.0;
    for (int lobe_axis = 0; lobe_axis < 3; lobe_axis++) {
        uvec2 pair = draftLobe(center_lobe + lobe_axis);
        positive_face_irradiance[lobe_axis] = total_weight * energy(pair.x);
        negative_face_irradiance[lobe_axis] = total_weight * energy(pair.y);
    }
    for (int neighbor_index = 0; KV_GI_FILTER > 0.0 && neighbor_index < 6; neighbor_index++) {
        ivec3 neighbor_offset = ivec3(0);
        neighbor_offset[neighbor_index >> 1] = (neighbor_index & 1) * 2 - 1;
        if (!inGrid(probe_cell + neighbor_offset)) continue;
        uvec2 neighbor_voxel = worldLoad(cell + neighbor_offset);
        uint neighbor_kind = worldKind(neighbor_voxel);
        if (neighbor_kind == KV_UNKNOWN || neighbor_kind == KV_SOLID || neighbor_kind == KV_GLASS
            || center_kind == KV_GLASS)
            continue;
        bool same_medium = (center_kind == KV_WATER) == (neighbor_kind == KV_WATER)
                           && (center_kind == KV_LEAVES) == (neighbor_kind == KV_LEAVES);
        float neighbor_weight = KV_GI_FILTER * (same_medium ? 1.0 : 0.16);
        neighbor_weight *= probeOpening(center_voxel, center_kind, neighbor_index)
                           * probeOpening(neighbor_voxel, neighbor_kind, neighbor_index ^ 1);
        if (neighbor_weight == 0.0) continue;
        int neighbor_lobe = 3 * draftIndex(cell + neighbor_offset);
        for (int axis_index = 0; axis_index < 3; axis_index++) {
            uvec2 pair = draftLobe(neighbor_lobe + axis_index);
            positive_face_irradiance[axis_index] += neighbor_weight * energy(pair.x);
            negative_face_irradiance[axis_index] += neighbor_weight * energy(pair.y);
        }
        total_weight += neighbor_weight;
    }
    BeamMasks visibility = classify_lamps(cell, center_kind, list_base);
    for (int lobe_axis = 0; lobe_axis < 3; lobe_axis++) {
        probeData[output_lobe + lobe_axis] = uvec2(packEnergy(positive_face_irradiance[lobe_axis] / total_weight),
                                                   packEnergy(negative_face_irradiance[lobe_axis] / total_weight))
                                             | beam_payload(visibility, lobe_axis);
    }
}
