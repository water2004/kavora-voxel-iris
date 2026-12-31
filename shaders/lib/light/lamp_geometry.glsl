#ifndef KV_LAMP_GEOMETRY
#define KV_LAMP_GEOMETRY
#include "/lib/surface/emission.glsl"
#include "/lib/core/cell.glsl"

// Center is relative to the cell corner. A sheet has a fixed projection
// axis (0..2). A bulb faces the receiver and a cube exposes up to three sides.
const int bulb_aperture = -1;
const int cube_aperture = -2;
struct LampGeometry {
    vec3 center;
    float radius;
    int axis;
};

LampGeometry sheet_geometry(uint faces) {
    int side = findLSB(faces);
    int axis = side >> 1;
    vec3 center = vec3(0.5);
    center[axis] = attachment_plane(side);
    return LampGeometry(center, panel_radius, axis);
}

LampGeometry model_geometry(int material, uint model) {
    uvec3 axes = unpack_model_axes(model);
    if (any(equal(axes, uvec3(0u))))
        return LampGeometry(vec3(0.5), is_panel_light(material) ? panel_radius : filament_radius, bulb_aperture);

    ivec3 lower = findLSB(axes), upper = findMSB(axes);
    ivec3 span = upper - lower;
    bool sprite = is_foliage(material) || is_coral(material) || is_amethyst_growth(material);
    // A buried cube may submit only its exposed side. Do not move its
    // source as neighbours hide or reveal faces.
    bool boundary_only = all(equal(axes & 254u, uvec3(0u)));
    if (boundary_only && !sprite)
        return LampGeometry(vec3(0.5), panel_radius, cube_aperture);

    vec3 center = vec3(lower + upper) / 16.0;
    // Use the middle extent for a compact emitter's width. A long shaft
    // or chain affects the center but must not turn it into a panel.
    int width = max(min(span.x, span.y), min(max(span.x, span.y), span.z));
    float radius = sprite ? filament_radius : max(filament_radius, panel_radius * float(width) / 8.0);
    // The projected aperture and fallback rays must stay inside the same cell.
    center = clamp(center, vec3(radius), vec3(1.0 - radius));
    return LampGeometry(center, radius, bulb_aperture);
}

// One light-list entry per block. Attached sheets share its flux and
// visibility bit, but each evaluates its own position and aperture.
struct BlockLamp {
    LampGeometry shape;
    float normalized_level;  // Fraction of full block light, independent of the source tint.
    vec3 tint;
    uint parts;
};

BlockLamp block_lamp(int block_class, uint model, float normalized_level, vec3 tint) {
    if (attached_faces(block_class)) {
        uint faces = model & attachment_mask;
        if (faces != 0u)
            return BlockLamp(sheet_geometry(faces), normalized_level, tint / float(bitCount(faces)), faces);
        // A shared regional slot lost the orientation, not the panel size.
        return BlockLamp(LampGeometry(vec3(0.5), panel_radius, bulb_aperture), normalized_level, tint, 1u);
    }
    return BlockLamp(model_geometry(block_material(block_class), model), normalized_level, tint, 1u);
}

BlockLamp block_lamp(uvec2 voxel) {
    vec3 tint = emitter_tint(cell_material(voxel.x), cell_color(voxel.x));
    return block_lamp(cell_class(voxel.x), voxel.y, cell_light_fraction(voxel.x), tint);
}

LampGeometry take_lamp_part(inout BlockLamp lamp) {
    LampGeometry current = lamp.shape;
    lamp.parts &= lamp.parts - 1u;
    if (lamp.parts != 0u) lamp.shape = sheet_geometry(lamp.parts);
    return current;
}
#endif
