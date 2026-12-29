// Model footprint in one voxel. A pane is the union of two strips.
// With no arms the strips coincide in the middle, with all four they
// form a cross. A width of one block collapses to the cube fast path.
struct WindowSpan {
    float entry;
    float exit_at;
    vec3 entry_normal;
    vec3 exit_normal;
};

vec3 window_axis(vec3 distances, float crossing) {
    if (crossing == distances.x) return vec3(1.0, 0.0, 0.0);
    if (crossing == distances.y) return vec3(0.0, 1.0, 0.0);
    return vec3(0.0, 0.0, 1.0);
}

WindowSpan window_box(vec3 origin, vec3 inverse_direction, vec3 low, vec3 high) {
    vec3 at_low = (low - origin) * inverse_direction;
    vec3 at_high = (high - origin) * inverse_direction;
    vec3 entering = min(at_low, at_high);
    vec3 leaving = max(at_low, at_high);
    float entry = max(entering.x, max(entering.y, entering.z));
    float exit_at = min(leaving.x, min(leaving.y, leaving.z));
    return WindowSpan(entry, exit_at, -sign(inverse_direction) * window_axis(entering, entry),
                      sign(inverse_direction) * window_axis(leaving, exit_at));
}

// The origin can be outside the pane or on any of its faces. Return
// only the first connected interval ahead. Traversal can encounter the
// second strip again after crossing air in the same cell.
WindowSpan window_span(uint model, vec3 origin, vec3 inverse_direction) {
    if ((model & full_window) != 0u) return window_box(origin, inverse_direction, vec3(0.0), vec3(1.0));
    float radius = float(max(0, findMSB((model & model_bits) >> 4u))) / 16.0;
    float low = 0.5 - radius, high = 0.5 + radius;
    WindowSpan along_x = window_box(origin, inverse_direction,
        vec3((model & 1u) != 0u ? 0.0 : low, 0.0, low),
        vec3((model & 2u) != 0u ? 1.0 : high, 1.0, high));
    WindowSpan along_z = window_box(origin, inverse_direction,
        vec3(low, 0.0, (model & 4u) != 0u ? 0.0 : low),
        vec3(high, 1.0, (model & 8u) != 0u ? 1.0 : high));
    if (along_x.exit_at <= max(0.0, along_x.entry)) return along_z;
    if (along_z.exit_at <= max(0.0, along_z.entry)) return along_x;
    if (along_x.exit_at < along_z.entry) return along_x;
    if (along_z.exit_at < along_x.entry) return along_z;
    return WindowSpan(min(along_x.entry, along_z.entry), max(along_x.exit_at, along_z.exit_at),
                      along_x.entry < along_z.entry ? along_x.entry_normal : along_z.entry_normal,
                      along_x.exit_at > along_z.exit_at ? along_x.exit_normal : along_z.exit_normal);
}

// Water fills the entire cell if covered by another water block.
float water_surface_height(ivec3 cell) {
    return kind_at(cell + ivec3(0, 1, 0)) == KV_WATER ? 1.0 : 8.0 / 9.0;
}
