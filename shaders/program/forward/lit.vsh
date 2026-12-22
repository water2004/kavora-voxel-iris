#include "/program/forward/common_vertex.glsl"
#include "/program/forward/common_light.glsl"

in ivec2 vaUV2;

// Forward-lit geometry without per-vertex normals (basic lines, damaged block overlay, generic textured quads).
void main() {
    vec4 camera_space_pos = init_forward_vertex();
    vec2 block_and_sky_light = clamp(vec2(vaUV2) / 240.0, 0.0, 1.0);
    vec3 pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    vertex_illumination.rgb = compute_forward_light(pos_relative_to_camera, block_and_sky_light, vec3(0.0, 1.0, 0.0), 0.28);
}
