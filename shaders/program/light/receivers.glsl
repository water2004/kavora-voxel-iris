#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lamp_cache.glsl"
#include "/lib/light/crowding.glsl"
#include "/lib/light/projection_grid.glsl"

layout(rgba32f) uniform writeonly image2D colorimg21;
uniform sampler2D colortex3;

// Each pixel owns at most one job. Flatten against the active viewport,
// which can be smaller than the backing storage with an upscaler.
layout(std430, binding = KV_BIND_LAMP_JOBS) buffer LampJobs {
    uint projection_pixel[];
};

void store_projection(ivec2 pixel, vec3 irradiance, vec3 moment) {
    imageStore(colorimg21, pixel, vec4(irradiance, encode_lamp_moment(moment, luminance(irradiance))));
}

struct ProjectionReceiver {
    vec3 camera_relative;
    vec3 normal;
    vec2 encoded_normal;
    int emitter_class;
};

// Both passes apply the same eligibility rules. A queued job stores only
// the pixel address, so the lighting pass can reload the exact surface.
bool read_receiver(ivec2 pixel, out ProjectionReceiver receiver) {
    if (any(lessThan(pixel, ivec2(0))) || any(greaterThanEqual(pixel, ivec2(render_extent())))) return false;
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * render_pixel_uv());
    if (!hit.found || voxel_support(hit.position, NEAR_LAMP_RADIUS) <= 0.0) return false;
    vec4 surface = texelFetch(colortex3, pixel, 0);
    vec3 normal = decode_octahedral(surface.xy);
    vec3 position = camera_to_grid(hit.position) + normal * lamp_receiver_bias;
    int tile = receiver_tile_index(position);
    if (lamp_tiles[tile].projected_pages == 0u || isolated_share(tile, position) == 1.0) return false;

    SurfaceLighting lighting = unpack_surface_lighting(surface);
    receiver = ProjectionReceiver(hit.position, normal, surface.xy, lighting.emitter_class);
    return true;
}
