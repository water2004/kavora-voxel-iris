layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(8, 320, 1);

#include "/lib/world/scene.glsl"
#include "/lib/light/field.glsl"
#include "/program/light/beam_visibility.glsl"

// Share the angular integration between face-connected samples in the same
// medium. Do not cross a wall or a colored pane to find a brighter estimate.
void main() {
    ivec3 probe_cell = probe_coordinates(gl_GlobalInvocationID.xy);
    ivec3 cell = probe_grid_origin() + probe_cell;
    int probe_index = probe_grid_index(probe_cell);
    int output_lobe = 3 * probe_index;
    int cluster = cluster_base(probe_index);
    invalidate_cluster(cluster);
    uvec2 center_voxel = load_voxel(cell);
    uint center_kind = voxel_kind(center_voxel);
    if (center_kind == KV_UNKNOWN || center_kind == KV_SOLID) {
        probe_data[output_lobe] = probe_data[output_lobe + 1] = probe_data[output_lobe + 2] = uvec2(0);
        return;
    }
    int center_lobe = 3 * draft_probe_index(cell);
    mat3 positive_face_irradiance, negative_face_irradiance;
    float total_weight = 2.0;
    for (int lobe_axis = 0; lobe_axis < 3; lobe_axis++) {
        uvec2 pair = draft_lobe_pair(center_lobe + lobe_axis);
        positive_face_irradiance[lobe_axis] = total_weight * unpack_radiance(pair.x);
        negative_face_irradiance[lobe_axis] = total_weight * unpack_radiance(pair.y);
    }
    for (int neighbor_index = 0; KV_GI_FILTER > 0.0 && neighbor_index < 6; neighbor_index++) {
        ivec3 neighbor_offset = face_step(neighbor_index);
        if (!in_probe_grid(probe_cell + neighbor_offset)) continue;
        uvec2 neighbor_voxel = load_voxel(cell + neighbor_offset);
        uint neighbor_kind = voxel_kind(neighbor_voxel);
        if (neighbor_kind == KV_UNKNOWN || neighbor_kind == KV_SOLID || neighbor_kind == KV_GLASS
            || center_kind == KV_GLASS)
            continue;
        bool same_medium = (center_kind == KV_WATER) == (neighbor_kind == KV_WATER)
                           && (center_kind == KV_LEAVES) == (neighbor_kind == KV_LEAVES);
        float neighbor_weight = KV_GI_FILTER * (same_medium ? 1.0 : 0.16);
        neighbor_weight *= probe_face_opening(center_voxel, center_kind, neighbor_index)
                           * probe_face_opening(neighbor_voxel, neighbor_kind, neighbor_index ^ 1);
        if (neighbor_weight == 0.0) continue;
        int neighbor_lobe = 3 * draft_probe_index(cell + neighbor_offset);
        for (int axis_index = 0; axis_index < 3; axis_index++) {
            uvec2 pair = draft_lobe_pair(neighbor_lobe + axis_index);
            positive_face_irradiance[axis_index] += neighbor_weight * unpack_radiance(pair.x);
            negative_face_irradiance[axis_index] += neighbor_weight * unpack_radiance(pair.y);
        }
        total_weight += neighbor_weight;
    }
    BeamMasks visibility = classify_lamps(cell, center_kind, cluster);
    for (int lobe_axis = 0; lobe_axis < 3; lobe_axis++) {
        uint positive = pack_radiance(positive_face_irradiance[lobe_axis] / total_weight);
        uint negative = pack_radiance(negative_face_irradiance[lobe_axis] / total_weight);
        probe_data[output_lobe + lobe_axis] = uvec2(positive, negative) | beam_payload(visibility, lobe_axis);
    }
}
