#include "/lib/core/bindings.glsl"
#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lamp_cache.glsl"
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

// The queue and projection pass read the same unmodified opaque G-buffer.
ProjectionReceiver projection_receiver(vec3 camera_relative, vec4 face) {
    SurfaceLighting lighting = unpack_surface_lighting(face);
    return ProjectionReceiver(camera_relative, decode_octahedral(face.xy), face.xy, lighting.emitter_class);
}
