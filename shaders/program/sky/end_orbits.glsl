layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(16, 1, 1);
#include "/lib/post/lens.glsl"

// In horizon units, the null geodesic equation for u = 1/r is
// u'' = 1.5 u^2 - u. Integrate in orbital angle rather than affine time.
// See E. Bruneton, Real-time High-Quality Rendering of Non-Rotating
// Black Holes (2020), Eq. 8. This table has one observer radius.
const float ORBIT_STEP = ORBIT_PI / float(ORBIT_ARC);
vec2 derivative(vec2 orbit_state) {
    return vec2(orbit_state.y, orbit_state.x * (1.5 * orbit_state.x - 1.0));
}

// One fourth-order Runge-Kutta step advances inverse radius and its angular derivative.
vec2 integrate_orbit_step(vec2 orbit_state) {
    if (orbit_state.x <= 0.0 || orbit_state.x >= 1.0) return orbit_state;
    vec2 initial_slope = derivative(orbit_state);
    vec2 first_midpoint_slope = derivative(orbit_state + 0.5 * ORBIT_STEP * initial_slope);
    vec2 second_midpoint_slope = derivative(orbit_state + 0.5 * ORBIT_STEP * first_midpoint_slope);
    vec2 final_slope = derivative(orbit_state + ORBIT_STEP * second_midpoint_slope);
    return orbit_state
           + (ORBIT_STEP / 6.0)
                 * (initial_slope + 2.0 * (first_midpoint_slope + second_midpoint_slope) + final_slope);
}

void main() {
    int orbit_index = int(gl_GlobalInvocationID.y) * 128 + int(gl_GlobalInvocationID.x);
    float alpha = clamp(orbit_angle(orbit_index), 0.0001, ORBIT_PI - 0.0001);
    vec2 initial = vec2(OBSERVER_U, ORBIT_FACTOR * cos(alpha) / sin(alpha));
    vec2 orbit_state = initial, half_turn_state = orbit_state, escape = vec2(0.0);
    // A plane through the origin intersects a ray once every half turn.
    // Save the two dominant disk images. Continue tracing to the celestial
    // sphere so a narrow arc of lensed stars can still escape beyond them.
    for (int step_index = 0; step_index < 5 * ORBIT_ARC; step_index++) {
        vec2 next_state = integrate_orbit_step(orbit_state);
        if (orbit_state.x > 0.0 && next_state.x <= 0.0) {
            float angle = ORBIT_STEP * (float(step_index) + orbit_state.x / (orbit_state.x - next_state.x));
            escape = vec2(cos(angle), sin(angle));
        }
        orbit_state = next_state;
        if (step_index == ORBIT_ARC - 1) half_turn_state = orbit_state;
        if (step_index >= ORBIT_ARC - 1 && (orbit_state.x <= 0.0 || orbit_state.x >= 1.0)) break;
    }
    // Re-evaluation keeps the 129-row working set out of private memory.
    for (int arc_index = 0; arc_index <= ORBIT_ARC; arc_index++) {
        vec2 inverse_radii = clamp(vec2(initial.x, half_turn_state.x), 0.0, 1.0);
        paths[arc_index * ORBIT_WIDTH + orbit_index] = uvec2(packHalf2x16(inverse_radii), packHalf2x16(escape));
        initial = integrate_orbit_step(initial);
        half_turn_state = integrate_orbit_step(half_turn_state);
    }
}
