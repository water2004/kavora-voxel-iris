#include "/program/forward/common_vertex.glsl"
#include "/program/forward/common_light.glsl"

uniform mat3 normalMatrix;
#include "/lib/iris/lightmap.glsl"
in vec3 vaNormal;

// Translucent entities and translucent block entities (e.g. slimes, banners, glass-like entity parts).
void main() {
    vec4 view_position = init_forward_vertex();
    vec2 block_and_sky_light = vertex_light_levels();
    vec3 pos_relative_to_camera = (gbufferModelViewInverse * view_position).xyz;
    vec3 world_normal = safe_normalize(mat3(gbufferModelViewInverse) * normalMatrix * vaNormal);
    float sun_facing_cosine = max(0.0, dot(world_normal, key_light_direction()));
    vertex_illumination.rgb =
        compute_forward_light(pos_relative_to_camera, block_and_sky_light, world_normal, sun_facing_cosine);
}
