#ifndef KV_VEGETATION
#define KV_VEGETATION
#include "/lib/world/directory.glsl"
#include "/lib/core/gbuffer.glsl"

// Sheets fixed to a support must stay in the same plane as their captured face.
bool sways_in_wind(int block_class) {
    return is_foliage(block_material(block_class)) && !attached_faces(block_class);
}

// The camera and the shadow map deform the same rest vertices. Keep the
// actual time and rain of each draw in the coefficients of the two waves.
// sin(space + time) = sin(space) * cos(time) + cos(space) * sin(time).
vec4 current_wind_basis() {
    vec2 phase = frameTimeCounter * vec2(2.1, 1.46);
    float amplitude = (0.026 + 0.042 * rainStrength) * KV_WAVING;
    return amplitude * vec4(cos(phase), sin(phase));
}

vec4 previous_wind_delta() {
    if (frameCounter <= 1) return vec4(0.0);
    return wind_basis[previous_frame_slot()] - wind_basis[current_frame_slot()];
}

// The largest possible change along each axis sets the scale of the two
// signed bytes. On a fast frame even a small fraction of a block is precise.
vec2 wind_travel(vec4 delta) {
    return sqrt(delta.xy * delta.xy + delta.zw * delta.zw);
}

vec2 evaluate_wind(vec4 basis, vec4 vertex) {
    return basis.xy * vertex.xy + basis.zw * vertex.zw;
}

// at_midBlock points towards the block centre in 1/64-block units.
// Leaf corners must agree even where neighbouring faces have different light.
vec4 wind_vertex(vec3 rest_position, int material_id, float mid_block_y, float sky_light) {
    vec2 world = cameraPosition.xz + rest_position.xz;
    float flex = material_id == MAT_LEAVES ? 0.3 : sky_light * smoothstep(0.0, 0.9, 0.5 - mid_block_y / 64.0);
    float phase_x = dot(world, vec2(0.51, 0.27));
    float phase_z = world.y * 0.51;
    return flex * vec4(sin(phase_x), cos(phase_z), cos(phase_x), -sin(phase_z));
}

// Interpolate the motion of the triangle, not a wind function evaluated
// at the already displaced fragment. The root stays fixed as the tip bends.
vec2 normalized_wind_motion(vec4 vertex) {
    vec4 delta = previous_wind_delta();
    return evaluate_wind(delta, vertex) / max(wind_travel(delta), vec2(1e-8));
}
vec2 wind_displacement(vec4 face_meta) {
    return unpack_wind_motion(face_meta) * wind_travel(previous_wind_delta());
}
#endif
