#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/distant.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex1, colortex3;
layout(rgba16f) uniform writeonly image2D colorimg18;

// Store unweighted regional irradiance in colortex18. The camera pass
// blends it with the near field. Both passes test support at the exact
// pixel center, before moving the lamp receiver off its surface.
vec3 regional_surface(ivec2 pixel) {
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * render_pixel_uv());
    if (!hit.found || voxel_support(hit.position, NEAR_LAMP_RADIUS) >= 1.0) return vec3(0.0);

    vec4 face_meta = texelFetch(colortex3, pixel, 0);
    vec3 normal = decode_octahedral(face_meta.xy);
    SurfaceLighting surface = unpack_surface_lighting(face_meta);
    float block_light = unpack_block_and_corner(texelFetch(colortex1, pixel, 0).z).x;
    LampOwner owner = emitter_owner(camera_to_grid(hit.position), normal, surface.emitter_class);
    vec3 receiver = hit.position + normal * lamp_receiver_bias;
    return regional_lighting(receiver, owner, normal, block_light);
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (!camera_ready() || any(greaterThanEqual(pixel, ivec2(render_extent())))) return;
    imageStore(colorimg18, pixel, vec4(regional_surface(pixel), 1.0));
}
