#include "/lib/light/shaft.glsl"
#include "/lib/light/blocker_mask.glsl"

// Full cubes project to at least the width of a light face. Its clipped
// silhouette reaches a corner, so a connected row only needs its edge.
void project_blocker(vec4 bounds, inout vec4 widths, inout vec4 heights) {
    vec2 begin = bounds.xy, end = bounds.zw;
    vec2 span = end - begin;
    vec4 overlap = vec4(begin.xx, 1.0 - end.xx) + vec4(begin.y, 1.0 - end.y, begin.y, 1.0 - end.y);
    bvec4 closer = greaterThan(vec4(span.x * span.y) * vec4(equal(overlap, vec4(0))), widths * heights);
    widths = mix(widths, vec4(span.x), closer);
    heights = mix(heights, vec4(span.y), closer);
}

// Four interior quadrature rays share each medium lookup.
// Slab intervals are clipped to the segment between receiver and lamp.
vec4 medium_lengths(vec3 lower, vec3 to_face, int axis, float radius) {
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

// The midpoint rule integrates the bilinear basis over each uncovered
// strip. Use interior samples for transmission to limit grazing bias.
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
    uvec4 model_coverage;
};

bool project_cell(inout FaceVisibility face, vec3 receiver, Aperture light, ivec3 cell, uint kind) {
    vec3 lower = vec3(cell) - receiver;
    if (kind == KV_SOLID) {
        project_blocker(lamp_bounds(light, lower, lower + 1.0), face.widths, face.heights);
    } else if (kind == KV_PARTIAL) {
        return project_model(face.model_coverage, light, cell, lower);
    } else {
        vec4 distance_in_medium = medium_lengths(lower, light.center, light.axis, light.radius);
        if (kind == KV_WATER) {
            // Absorption is additive in optical depth, even across
            // disconnected intervals and multiple layers of glass.
            face.optical_depth += outerProduct(waterAttenuation(viewerClimate()) * log2(exp(1.0)), distance_in_medium);
        } else {
            vec3 tint = transmission(geometry_at(cell) & geometry_payload);
            // Foliage is a single canopy filter per cell, not a volume.
            if (kind == KV_LEAVES) distance_in_medium = vec4(greaterThan(distance_in_medium, vec4(0.0)));
            face.optical_depth -= outerProduct(log2(tint), distance_in_medium);
        }
    }
    return true;
}

// Resolve inconclusive beams from the shared world directory.
// An alpha cutout requires the detailed mask traversal.
bool project_shaft(inout FaceVisibility face, vec3 receiver, Aperture light, ivec3 target, float inset) {
    ivec3 origin = ivec3(floor(receiver));
    LampShaft shaft = lamp_shaft(target - origin, inset);
    for (int slab = 0; slab <= shaft.length_cells; ++slab) {
        ivec2 first_cell, last_cell;
        shaft_bounds(shaft, slab, first_cell, last_cell);
        for (int row = first_cell.y; row <= last_cell.y; ++row) {
            for (int column = first_cell.x; column <= last_cell.x; ++column) {
                ivec3 cell = origin + shaft_offset(shaft, slab, row, column);
                if (cell == target) continue;
                uint kind = kind_at(cell);
                if (!blocks_lamp(kind)) continue;
                if (!project_cell(face, receiver, light, cell, kind)) return false;
            }
        }
    }
    return true;
}

vec3 integrated_transmission(FaceVisibility face) {
    vec4 weights;
    if (any(notEqual(face.model_coverage, uvec4(0u)))) {
        // Union with full blocks so that overlapping silhouettes only
        // extinguish the same patch of the light once.
        uvec4 coverage = face.model_coverage;
        if (any(greaterThan(face.widths, vec4(0.0)))) {
            uvec4 left = columns_before(face.widths.x) & rows_before(face.heights.x);
            left |= columns_before(face.widths.y) & ~rows_before(1.0 - face.heights.y);
            uvec4 right = ~columns_before(1.0 - face.widths.z) & rows_before(face.heights.z);
            right |= ~columns_before(1.0 - face.widths.w) & ~rows_before(1.0 - face.heights.w);
            coverage |= left | right;
        }
        // Retain which quadrant was blocked when filtering glass behind
        // a silhouette. Each quadrant contains exactly 32 samples.
        uvec4 lower_rows = ~coverage & rows_before(0.5);
        uvec4 upper_rows = ~coverage & ~rows_before(0.5);
        uvec4 left_half = columns_before(0.5);
        weights.x = dot(vec4(bitCount(lower_rows & left_half)), vec4(1.0 / 128.0));
        weights.y = dot(vec4(bitCount(upper_rows & left_half)), vec4(1.0 / 128.0));
        weights.z = dot(vec4(bitCount(lower_rows & ~left_half)), vec4(1.0 / 128.0));
        weights.w = dot(vec4(bitCount(upper_rows & ~left_half)), vec4(1.0 / 128.0));
    } else {
        weights = aperture_weights(face.widths, face.heights);
    }
    vec3 transmitted = vec3(0.0);
    for (int sample_index = 0; sample_index < 4; ++sample_index)
        transmitted += weights[sample_index] * exp2(-face.optical_depth[sample_index]);
    return transmitted;
}
