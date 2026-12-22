#include "/program/forward/common_vertex.glsl"
#include "/program/forward/common_light.glsl"

uniform mat3 normalMatrix;
in ivec2 vaUV2;
in vec3 vaNormal;

// Translucent entities and translucent block entities (e.g. slimes, banners, glass-like entity parts).
void main() {
    vec4 camera_space_pos = init_forward_vertex();
    vec2 block_and_sky_light = clamp(vec2(vaUV2) / 240.0, 0.0, 1.0);
    vec3 pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    vec3 world_normal = safeUnit(mat3(gbufferModelViewInverse) * normalMatrix * vaNormal);
    float sun_facing_cosine = max(0.0, dot(world_normal, keyDir()));
    vertex_illumination.rgb = compute_forward_light(pos_relative_to_camera, block_and_sky_light, world_normal, sun_facing_cosine);
}
