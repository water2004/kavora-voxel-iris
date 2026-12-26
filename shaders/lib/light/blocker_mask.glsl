// Rasterize the union of opaque blocker silhouettes on the light, in
// light coordinates. Each word is a Latin hypercube with one point in
// every row and column. Four subcell shifts give 128 different levels
// even along a horizontal or vertical shadow edge. No RNG or frame phase.
uvec4 prefix_mask(float edge, vec4 offsets) {
    uvec4 count = uvec4(clamp(ceil(edge * 32.0 - offsets), 0.0, 32.0));
    uvec4 bits = (uvec4(1u) << min(count, uvec4(31u))) - 1u;
    return bits | (uvec4(equal(count, uvec4(32u))) << 31u);
}

uvec4 columns_before(float edge) {
    return prefix_mask(edge, vec4(0.125, 0.375, 0.625, 0.875));
}

// Row i maps to the column obtained by reversing its five index bits.
// Swap bit positions 0 and 4, then 1 and 3, in all 32 indices at once.
// Mirroring and a half-width shift interleave the four point sets.
uvec4 rows_before(float edge) {
    uvec4 rows = prefix_mask(edge, vec4(0.375, 0.875, 0.125, 0.625));
    uvec4 swap_pairs = (rows ^ (rows >> 15u)) & 0x0000aaaau;
    rows ^= swap_pairs ^ (swap_pairs << 15u);
    swap_pairs = (rows ^ (rows >> 6u)) & 0x00cc00ccu;
    rows ^= swap_pairs ^ (swap_pairs << 6u);
    rows.zw = (rows.zw << 16u) | (rows.zw >> 16u);
    rows.yw = bitfieldReverse(rows.yw);
    return rows;
}

struct Aperture {
    vec3 center;
    int axis;
    float radius;
};

vec2 transverse(vec3 point, int axis) {
    return axis == 0 ? point.yz : axis == 1 ? point.zx : point.xy;
}

// Conservative bounds on a perspective projection clipped to the segment.
// Clipping in depth first also handles faces crossing the receiver plane.
vec4 lamp_bounds(Aperture light, vec3 lower, vec3 upper) {
    vec2 depth = vec2(lower[light.axis], upper[light.axis]) / light.center[light.axis];
    float near_plane = max(0.00001, min(depth.x, depth.y));
    float far_plane = min(1.0, max(depth.x, depth.y));
    if (near_plane > far_plane) return vec4(0.0);
    vec2 minimum = transverse(lower, light.axis);
    vec2 maximum = transverse(upper, light.axis);
    vec2 center = transverse(light.center, light.axis);
    vec2 first = min(minimum / near_plane, minimum / far_plane);
    vec2 last = max(maximum / near_plane, maximum / far_plane);
    return clamp(0.5 + (vec4(first, last) - center.xyxy) / (2.0 * light.radius), 0.0, 1.0);
}

void rasterize_blocker(inout uvec4 coverage, vec4 bounds) {
    if (any(greaterThanEqual(bounds.xy, bounds.zw))) return;
    uvec4 columns = columns_before(bounds.z) ^ columns_before(bounds.x);
    uvec4 rows = rows_before(bounds.w) ^ rows_before(bounds.y);
    coverage |= columns & rows;
}

void project_panel(inout uvec4 coverage, Aperture light, vec3 cell_corner, uint face) {
    uint side = (face >> 20u) & 7u;
    int axis = int(side >> 1u);
    float depth = float(((face >> 16u) & 15u) + (side & 1u)) / 16.0;
    float plane = cell_corner[axis] + depth;
    // The near, front-facing surface already accounts for the back.
    if ((side & 1u) != 0u ? plane >= 0.0 : plane <= 0.0) return;
    // No ray can reach a plane beyond the light or behind the receiver.
    float reach = light.center[axis] * sign(plane) + (axis == light.axis ? 0.0 : light.radius);
    if (abs(plane) >= reach) return;
    uvec4 edges = (uvec4(face) >> uvec4(0, 4, 8, 12)) & 15u;
    vec3 lower = vec3(depth, vec2(edges.xz) / 16.0);
    vec3 upper = vec3(depth, (vec2(edges.yw) + 1.0) / 16.0);
    lower = axis == 0 ? lower : axis == 1 ? lower.zxy : lower.yzx;
    upper = axis == 0 ? upper : axis == 1 ? upper.zxy : upper.yzx;
    rasterize_blocker(coverage, lamp_bounds(light, cell_corner + lower, cell_corner + upper));
}

// Use the same captured rectangles as detailed ray queries. Alpha cutouts
// retain the exact occupancy traversal instead of casting a solid shadow.
bool project_model(inout uvec4 coverage, Aperture light, uint geometry, vec3 cell_corner) {
    uint handle = shadow_handle(geometry);
    if (handle == 0u) {
        uvec3 axes = unpack_model_axes(geometry);
        vec3 lower = cell_corner + vec3(findLSB(axes)) * 0.125;
        vec3 upper = cell_corner + vec3(findMSB(axes)) * 0.125;
        rasterize_blocker(coverage, lamp_bounds(light, lower, upper));
        return true;
    }
    vec4 bounds = lamp_bounds(light, cell_corner, cell_corner + 1.0);
    if (any(greaterThanEqual(bounds.xy, bounds.zw))) return true;
    uint head = directory[mask_offset(handle) + mask_words];
    if (head == 0u) return false;
    // Full sides and explicit panels use the same projection. Visit the
    // inline sides first so a sealed aperture needs no panel list reads.
    uint sides = (head >> 25u) & 63u;
    uint record = head & face_index_mask;
    while ((sides | record) != 0u && any(notEqual(coverage, uvec4(0xffffffffu)))) {
        uint panel;
        if (sides != 0u) {
            uint side = uint(findLSB(sides));
            sides &= sides - 1u;
            panel = (side << 20u) | ((side & 1u) * 0xf0000u) | 0xf0f0u;
        } else {
            uint slot = face_base + face_words * (record - 1u);
            panel = directory[slot];
            record = directory[slot + 1u];
        }
        project_panel(coverage, light, cell_corner, panel);
    }
    return true;
}
