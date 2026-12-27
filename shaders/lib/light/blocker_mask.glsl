#include "/lib/world/panels.glsl"

// The k-th sample lies at (k + 0.5) / 128. Edges are half-open:
// a sample exactly on an edge belongs to the rectangle starting there.
int prefix_length(float edge) {
    return int(clamp(ceil(edge * 128.0 - 0.5), 0.0, 128.0));
}

uvec4 columns_before(float edge) {
    return column_prefix[prefix_length(edge)];
}

uvec4 rows_before(float edge) {
    return row_prefix[prefix_length(edge)];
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

void project_panel(inout uvec4 coverage, Aperture light, vec3 cell_corner, ModelPanel panel) {
    uint axis = panel.side >> 1u;
    uint plane = panel_plane(panel);
    float plane_offset = cell_corner[axis] + float(plane) / 16.0;
    // The near, front-facing surface already accounts for the back.
    if ((panel.side & 1u) != 0u ? plane_offset >= 0.0 : plane_offset <= 0.0) return;
    float reach = light.center[axis] * sign(plane_offset) + (int(axis) == light.axis ? 0.0 : light.radius);
    if (abs(plane_offset) >= reach) return;
    vec3 lower = vec3(panel_point(axis, plane, panel.first)) / 16.0;
    vec3 upper = vec3(panel_point(axis, plane, panel.last + 1u)) / 16.0;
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
    PanelRange panels = load_panel_range(handle);
    // Alpha-tested masks have thickness, even for planar panels. Test the
    // full block before falling back to occupancy rays in that case.
    bool cutout = panels.count == 0u;
    vec4 bounds = cutout ? lamp_bounds(light, cell_corner, cell_corner + 1.0)
                         : lamp_bounds(light, cell_corner + vec3(panels.lower) / 16.0,
                                       cell_corner + vec3(panels.upper) / 16.0);
    if (any(greaterThanEqual(bounds.xy, bounds.zw))) return true;
    if (cutout) return false;
    for (uint index = 0u; index < panels.count; index++) {
        if (coverage == uvec4(0xffffffffu)) break;
        project_panel(coverage, light, cell_corner, decode_panel(directory[panels.first + index]));
    }
    return true;
}
