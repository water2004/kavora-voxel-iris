// The prepass and surface queries must bound the same source.
// A proof covers every emitting surface in a cell, including opposite walls.
float emitter_inset(LampGeometry shape) {
    if (shape.axis != bulb_aperture) return 0.0;
    return max(0.0, 0.5 - peak(abs(shape.center - 0.5)) - shape.radius);
}

struct LampShaft {
    int axis;
    int length_cells;
    ivec3 direction;
    vec2 span;
    vec2 lower_slope;
    vec2 upper_slope;
};

LampShaft lamp_shaft(ivec3 delta, float inset) {
    ivec3 distance_cells = abs(delta);
    int count = max(distance_cells.x, max(distance_cells.y, distance_cells.z));
    int axis = distance_cells.x == count ? 0 : distance_cells.y == count ? 1 : 2;
    vec2 span = vec2(axis == 0 ? distance_cells.yz : axis == 1 ? distance_cells.xz : distance_cells.xy);
    vec2 lower_slope = (span + inset) / (float(count) - inset);
    vec2 upper_slope = max(vec2(0.0), span - inset) / (float(count) + inset);
    return LampShaft(axis, count, sign(delta), span, lower_slope, upper_slope);
}

void shaft_bounds(LampShaft shaft, int slab, out ivec2 first_cell, out ivec2 last_cell) {
    first_cell = ivec2(floor(shaft.lower_slope * float(max(0, slab - 1)) + 0.00001));
    last_cell = min(ivec2(shaft.span), ivec2(ceil(shaft.upper_slope * float(slab + 1) - 0.00001)));
}

ivec3 shaft_offset(LampShaft shaft, int slab, int row, int column) {
    ivec3 delta = shaft.axis == 0   ? ivec3(slab, column, row)
                  : shaft.axis == 1 ? ivec3(column, slab, row)
                                    : ivec3(column, row, slab);
    return delta * shaft.direction;
}
