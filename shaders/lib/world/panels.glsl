#ifndef KV_MODEL_PANELS
#define KV_MODEL_PANELS
#include "/lib/world/shape_pool.glsl"

// One axis-aligned face in a 16³ mask. first and last are inclusive
// coordinates along the two transverse axes, in cyclic XYZ order.
// The occupied layer is just inside the physical plane of the face.
struct ModelPanel {
    uint side; // 2 * axis + positive-facing bit
    uint layer;
    uvec2 first;
    uvec2 last;
};

uvec3 panel_point(uint axis, uint plane, uvec2 transverse) {
    uvec3 point = uvec3(plane, transverse);
    return axis == 0u ? point : axis == 1u ? point.zxy : point.yzx;
}

uint panel_plane(ModelPanel panel) {
    return panel.layer + (panel.side & 1u);
}

// Bits 0..15 store the two inclusive ranges. Layer and side follow.
uint encode_panel(ModelPanel panel) {
    return panel.first.x | (panel.last.x << 4u) | (panel.first.y << 8u) | (panel.last.y << 12u)
           | (panel.layer << 16u) | (panel.side << 20u);
}

ModelPanel decode_panel(uint word) {
    uvec4 edges = (uvec4(word) >> uvec4(0, 4, 8, 12)) & 15u;
    return ModelPanel((word >> 20u) & 7u, (word >> 16u) & 15u, edges.xz, edges.yw);
}

// The bounds enclose physical planes, including both block boundaries
// [0, 16]. A zero count tells area lights to walk the alpha-tested mask.
struct PanelRange {
    uint first;
    uint count;
    uvec3 lower;
    uvec3 upper;
};

const uvec3 panel_bound_shifts = uvec3(0, 5, 10);

void store_panel_range(uint mask_address, PanelRange panels) {
    uint address = mask_address + mask_words;
    uvec3 fields = (panels.lower | (panels.upper << 15u)) << panel_bound_shifts;
    directory[address] = panels.first;
    directory[address + 1u] = panels.count;
    directory[address + 2u] = fields.x | fields.y | fields.z;
}

PanelRange load_panel_range(uint handle) {
    uint address = mask_offset(handle) + mask_words;
    uvec3 fields = uvec3(directory[address + 2u]) >> panel_bound_shifts;
    return PanelRange(directory[address], directory[address + 1u], fields & 31u, (fields >> 15u) & 31u);
}
#endif
