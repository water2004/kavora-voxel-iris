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
    vec4 inverse_horizontal = 1.0 / mix(horizontal_delta, vec4(1e-20), equal(horizontal_delta, vec4(0.0)));
    vec4 inverse_vertical = 1.0 / mix(vertical_delta, vec4(1e-20), equal(vertical_delta, vec4(0.0)));
    vec4 left = lower[horizontal] * inverse_horizontal;
    vec4 right = (lower[horizontal] + 1.0) * inverse_horizontal;
    vec4 bottom = lower[vertical] * inverse_vertical;
    vec4 top = (lower[vertical] + 1.0) * inverse_vertical;
    enter = max(enter, max(min(left, right), min(bottom, top)));
    leave = min(leave, min(max(left, right), max(bottom, top)));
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

bool project_cell(inout FaceVisibility face, vec3 receiver, Aperture light, ivec3 cell, uint geometry) {
    uint kind = geometry_kind(geometry);
    vec3 lower = vec3(cell) - receiver;
    if (kind == KV_SOLID) {
        project_blocker(lamp_bounds(light, lower, lower + 1.0), face.widths, face.heights);
    } else if (kind == KV_PARTIAL) {
        return project_model(face.model_coverage, light, geometry, lower);
    } else {
        vec4 distance_in_medium = medium_lengths(lower, light.center, light.axis, light.radius);
        if (kind == KV_WATER) {
            // Absorption is additive in optical depth, even across
            // disconnected intervals and multiple layers of glass.
            face.optical_depth += outerProduct(voxel_water_extinction(geometry) * log2(exp(1.0)), distance_in_medium);
        } else {
            vec3 tint = cell_transmission(geometry & geometry_payload);
            // Foliage is a single canopy filter per cell, not a volume.
            if (kind == KV_LEAVES) distance_in_medium = vec4(greaterThan(distance_in_medium, vec4(0.0)));
            face.optical_depth -= outerProduct(log2(tint), distance_in_medium);
        }
    }
    return true;
}

// Walk along the major axis of the segment. A face may be almost
// edge-on, so clip the transverse bounds at both ends of each slab.
bool project_beam(inout FaceVisibility face, vec3 receiver, Aperture light, ivec3 target, ivec3 last_cell,
                  out float clear_fraction) {
    clear_fraction = 0.0;
    vec3 span = abs(light.center);
    int axis = span.x >= max(span.y, span.z) ? 0 : span.y >= span.z ? 1 : 2;
    vec3 radius = vec3(light.radius);
    radius[light.axis] = 0.0;
    vec2 transverse_origin = transverse(receiver, axis);
    vec2 center = transverse(light.center, axis);
    vec2 half_size = transverse(radius, axis);
    vec2 depths = span[axis] + vec2(-radius[axis], radius[axis]);
    // A receiver in the plane of a sheet or inside its projected depth
    // interval needs finite segments instead of a perspective divide.
    if (depths.x <= 0.0 || span[light.axis] < 1e-5) return false;
    vec2 lower_slope = min((center - half_size) / depths.x, (center - half_size) / depths.y);
    vec2 upper_slope = max((center + half_size) / depths.x, (center + half_size) / depths.y);
    int direction = int(sign(light.center[axis]));
    ivec3 origin = ivec3(floor(receiver));
    int layers = abs(last_cell[axis] - origin[axis]) + 1;
    float end = direction > 0 ? 1.0 - fract(receiver[axis]) : fract(receiver[axis]);
    float begin = 0.0;
    float first_blocker = depths.y;
    ivec2 start = ivec2(transverse(vec3(origin), axis));
    ivec2 finish = ivec2(transverse(vec3(last_cell), axis));
    for (int slab = 0; slab < layers; ++slab) {
        float last = min(depths.y, end);
        ivec2 lower = ivec2(floor(transverse_origin + min(lower_slope * begin, lower_slope * last)));
        ivec2 upper = ivec2(floor(transverse_origin + max(upper_slope * begin, upper_slope * last)));
        lower = max(lower, min(start, finish));
        upper = min(upper, max(start, finish));
        int axial = origin[axis] + direction * slab;
        ivec2 cursor = lower;
        while (cursor.y <= upper.y && lower.x <= upper.x) {
            ivec3 cell = axis == 0 ? ivec3(axial, cursor)
                       : axis == 1 ? ivec3(cursor.y, axial, cursor.x) : ivec3(cursor, axial);
            if (++cursor.x > upper.x) {
                cursor.x = lower.x;
                ++cursor.y;
            }
            if (cell == target) continue;
            uint geometry = directory[cell_geometry_address(cell)];
            uint kind = geometry_kind(geometry);
            if (!blocks_lamp(kind)) continue;
            first_blocker = min(first_blocker, begin);
            if (!project_cell(face, receiver, light, cell, geometry)) {
                // All planar samples lie inside the beam. Even its farthest
                // corner is still in clear space before this fraction.
                clear_fraction = first_blocker / depths.y;
                return false;
            }
            if (kind == KV_SOLID && any(equal(face.widths * face.heights, vec4(1.0)))) return true;
        }
        begin = end;
        end += 1.0;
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
