#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/distant.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex1, colortex3;
layout(rgba32f) uniform writeonly image2D colorimg21;

// The regional walk and the detailed near solver use different working
// sets. Resolve just the former here, before the camera pass blends them.
// Keep one full-precision result per receiver, including the transition.
vec3 regional_surface(ivec2 pixel) {
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * pixelSize());
    if (!hit.found || voxel_support(hit.position, NEAR_LAMP_RADIUS) >= 1.0) return vec3(0.0);

    vec4 face = texelFetch(colortex3, pixel, 0);
    vec3 normal = octDecode(face.xy);
    SurfaceLighting surface = unpack_surface_lighting(face);
    float block_light = unpack_block_and_corner(texelFetch(colortex1, pixel, 0).z).x;
    ivec3 owner = emitter_owner(cellSpace(hit.position), normal, surface.emitter_class);
    return regional_lighting(hit.position + normal * lamp_receiver_bias, owner, normal, block_light);
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (!camera_ready() || any(greaterThanEqual(pixel, ivec2(renderSize())))) return;
    imageStore(colorimg21, pixel, vec4(regional_surface(pixel), 1.0));
}
