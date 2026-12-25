#include "/lib/light/shaft.glsl"

// All opaque candidates span a full voxel, at least as large as a
// lamp face. Their clipped projection reaches a corner of the face.
// Project each box once in the two tangent axes, keeping the dominant
// rectangle at each corner. A connected row thus contributes its outer edge.
void project_blocker(vec3 lower, vec3 to_face, int axis, float radius, inout vec4 widths, inout vec4 heights) {
    vec2 depth = (lower[axis] + vec2(0.0, 1.0)) / to_face[axis];
    float near_plane = max(0.00001, min(depth.x, depth.y));
    float far_plane = min(1.0, max(depth.x, depth.y));
    if (near_plane >= far_plane) return;
    int horizontal = (axis + 1) % 3;
    int vertical = (axis + 2) % 3;
    vec2 minimum = vec2(lower[horizontal], lower[vertical]);
    vec2 maximum = minimum + 1.0;
    vec2 center = vec2(to_face[horizontal], to_face[vertical]);
    vec2 begin = clamp(0.5 + (min(minimum / near_plane, minimum / far_plane) - center) / (2.0 * radius), 0.0, 1.0);
    vec2 end = clamp(0.5 + (max(maximum / near_plane, maximum / far_plane) - center) / (2.0 * radius), 0.0, 1.0);
    vec2 span = end - begin;
    vec4 overlap = vec4(begin.xx, 1.0 - end.xx) + vec4(begin.y, 1.0 - end.y, begin.y, 1.0 - end.y);
    bvec4 closer = greaterThan(vec4(span.x * span.y) * vec4(equal(overlap, vec4(0))), widths * heights);
    widths = mix(widths, vec4(span.x), closer);
    heights = mix(heights, vec4(span.y), closer);
}

// Four interior quadrature rays in parallel. Only glass needs path lengths.
// Slab intervals are clipped to the segment between receiver and lamp.
vec4 glass_lengths(vec3 lower, vec3 to_face, int axis, float radius) {
    // Two Gauss-Legendre nodes on each axis leave equal weights in free space.
    float offset = radius * inversesqrt(3.0);
    int horizontal = (axis + 1) % 3;
    int vertical = (axis + 2) % 3;
    vec4 horizontal_delta = to_face[horizontal] + offset * vec4(-1.0, -1.0, 1.0, 1.0);
    vec4 vertical_delta = to_face[vertical] + offset * vec4(-1.0, 1.0, -1.0, 1.0);
    vec2 axial = (lower[axis] + vec2(0.0, 1.0)) / to_face[axis];
    vec4 enter = vec4(max(0.0, min(axial.x, axial.y)));
    vec4 leave = vec4(min(1.0, max(axial.x, axial.y)));
    vec4 inv_u = 1.0 / mix(horizontal_delta, vec4(1e-20), equal(horizontal_delta, vec4(0.0)));
    vec4 inv_v = 1.0 / mix(vertical_delta, vec4(1e-20), equal(vertical_delta, vec4(0.0)));
    vec4 u0 = lower[horizontal] * inv_u, u1 = (lower[horizontal] + 1.0) * inv_u;
    vec4 v0 = lower[vertical] * inv_v, v1 = (lower[vertical] + 1.0) * inv_v;
    enter = max(enter, max(min(u0, u1), min(v0, v1)));
    leave = min(leave, min(max(u0, u1), max(v0, v1)));
    vec4 lengths = sqrt(horizontal_delta * horizontal_delta + vertical_delta * vertical_delta
                        + to_face[axis] * to_face[axis]);
    return lengths * max(vec4(0.0), leave - enter);
}

// Integrate the bilinear weights over the
// uncovered aperture. Within a rectangular strip, the midpoint rule
// integrates the four corner weights exactly. Sample transmission inside
// each quadrant so a grazing path cannot dominate a whole lamp face.
vec4 aperture_weights(vec4 widths, vec4 heights) {
    vec4 edges = vec4(widths.xy, 1.0 - widths.zw);
    vec4 sorted_pairs = vec4(min(edges.xy, edges.zw), max(edges.xy, edges.zw));
    vec4 sorted_halves = vec4(min(sorted_pairs.xz, sorted_pairs.yw), max(sorted_pairs.xz, sorted_pairs.yw));
    vec4 sorted_edges = vec4(sorted_halves.x, min(sorted_halves.y, sorted_halves.z),
                             max(sorted_halves.y, sorted_halves.z), sorted_halves.w);
    vec4 weights = vec4(0.0);
    float strip_start = 0.0;
    for (int strip = 0; strip <= 4; strip++) {
        float strip_end = strip < 4 ? sorted_edges[min(strip, 3)] : 1.0;
        float midpoint = 0.5 * (strip_start + strip_end);
        vec4 blocked_heights =
            heights * vec4(lessThan(vec4(midpoint, midpoint, 1.0 - midpoint, 1.0 - midpoint), widths));
        float from_bottom = max(blocked_heights.x, blocked_heights.z);
        float from_top = max(blocked_heights.y, blocked_heights.w);
        float area = max(0.0, 1.0 - from_bottom - from_top) * (strip_end - strip_start);
        float vertical = 0.5 * (1.0 + from_bottom - from_top);
        weights += area * vec4(vec2(1.0 - midpoint), vec2(midpoint))
                 * vec4(1.0 - vertical, vertical, 1.0 - vertical, vertical);
        strip_start = strip_end;
    }
    return weights;
}

struct FaceVisibility {
    vec4 widths;
    vec4 heights;
    mat4x3 optical_depth;
};

void project_cell(inout FaceVisibility face, vec3 receiver, vec3 to_face, int axis, ivec3 cell, uint kind) {
    vec3 lower = vec3(cell) - receiver;
    float radius = emitterRadius(KV_SOLID);
    if (kind == KV_SOLID) {
        project_blocker(lower, to_face, axis, radius, face.widths, face.heights);
    } else {
        vec3 tint = transmission(geometry_at(cell) & geometry_payload);
        face.optical_depth -= outerProduct(log2(tint), glass_lengths(lower, to_face, axis, radius));
    }
}

// A missing list changes only where candidates come from. In particular,
// neither a list overflow nor a camera move may switch to point shadows.
bool project_shaft(inout FaceVisibility face, vec3 receiver, vec3 to_face, int axis, ivec3 target,
                   int list_base, ivec2 range) {
    if (range.y > range.x) {
        for (int word = range.x; word < range.y; ++word) {
            ivec3 cell;
            uint kind;
            load_geometry(list_base, word, cell, kind);
            project_cell(face, receiver, to_face, axis, cell, kind);
        }
        return true;
    }

    ivec3 origin = ivec3(floor(receiver));
    LampShaft shaft = lamp_shaft(target - origin, 0.0);
    for (int slab = 0; slab <= shaft.length_cells; ++slab) {
        ivec2 first_cell, last_cell;
        shaft_bounds(shaft, slab, first_cell, last_cell);
        for (int row = first_cell.y; row <= last_cell.y; ++row) {
            for (int column = first_cell.x; column <= last_cell.x; ++column) {
                ivec3 cell = origin + shaft_offset(shaft, slab, row, column);
                if (cell == target) continue;
                uint kind = kind_at(cell);
                if (!blocks_lamp(kind)) continue;
                if (kind != KV_SOLID && kind != KV_GLASS) return false;
                project_cell(face, receiver, to_face, axis, cell, kind);
            }
        }
    }
    return true;
}

vec3 integrated_transmission(FaceVisibility face) {
    vec4 weights = aperture_weights(face.widths, face.heights);
    vec3 transmitted = vec3(0.0);
    for (int sample_index = 0; sample_index < 4; ++sample_index)
        transmitted += weights[sample_index] * exp2(-face.optical_depth[sample_index]);
    return transmitted;
}
