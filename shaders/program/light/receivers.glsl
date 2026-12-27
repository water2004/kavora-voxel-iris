#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lamp_cache.glsl"
#include "/lib/light/crowding.glsl"

layout(rgba16f) uniform writeonly image2D colorimg18;
uniform sampler2D colortex3;

// Each pixel owns at most one job. Flatten against the active viewport,
// which can be smaller than the backing storage with an upscaler.
layout(std430, binding = KV_BIND_LAMP_JOBS) buffer LampJobs {
    uint projection_pixel[];
};

vec4 read_receiver(ivec2 pixel, out vec2 encoded_normal) {
    encoded_normal = vec2(0.0);
    if (any(lessThan(pixel, ivec2(0))) || any(greaterThanEqual(pixel, ivec2(renderSize()))))
        return vec4(0.0);
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * pixelSize());
    if (!hit.found || voxel_support(hit.position, NEAR_LAMP_RADIUS) <= 0.0) return vec4(0.0);
    vec4 surface = texelFetch(colortex3, pixel, 0);
    encoded_normal = surface.xy;
    vec3 normal = octDecode(surface.xy);
    vec3 receiver = cellSpace(hit.position) + normal * lamp_receiver_bias;
    int tile = receiver_tile_index(receiver);
    if (lamp_tiles[tile].projected_pages == 0u || isolated_share(tile, receiver) == 1.0) return vec4(0.0);
    // Reserve zero for missing receivers. Keep the emitter class so that
    // a sheet cannot borrow the projection made for its supporting wall.
    SurfaceLighting lighting = unpack_surface_lighting(surface);
    return vec4(hit.position, float(1 + lighting.emitter_class));
}
