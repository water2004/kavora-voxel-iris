#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/world/screen_trace.glsl"
#include "/lib/environment/incident_sky.glsl"
#include "/program/light/incident.glsl"
#include "/lib/surface/vegetation.glsl"
#include "/lib/core/blue_noise.glsl"

uniform sampler2D colortex1, colortex6;
#include "/program/light/irradiance_grid.glsl"
#include "/program/light/diffuse_history.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(0.5, 0.5);
layout(rgba16f) uniform writeonly image2D colorimg11;
layout(rgba16f) uniform writeonly image2D colorimg12;

// Scramble each scale independently. Adjacent receivers cover
// complementary parts of the cosine-weighted hemisphere.
vec2 diffuse_sample(ivec2 pixel) {
    ivec2 stratum = ivec2(0);
    for (int level = 0; level < 3; ++level) {
        ivec2 tile = pixel >> (level + 1);
        ivec2 permutation = ivec2(blue_noise_pair(tile, false) * 2.0);
        ivec2 quadrant = ((pixel >> level) ^ permutation) & 1;
        stratum = (stratum << 1) | quadrant;
    }
    vec2 pattern = (vec2(stratum) + blue_noise_pair(pixel, false)) * (1.0 / 8.0);
    // Rotate the complete pattern. Jitter inside one fixed stratum would
    // keep sampling just 1/64 of the hemisphere on a stationary surface.
    return temporal_sampling_enabled ? fract(pattern + blue_noise_pair(ivec2(0), true)) : pattern;
}

// Cosine-weighted sampling already includes the Lambert factor. Rotate into
// the normal map's hemisphere but never launch through the supporting face.
vec3 diffuse_direction(vec3 normal, vec3 face, vec2 sample_pair) {
    vec3 reference = abs(normal.z) < 0.95 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
    vec3 tangent = normalize(cross(reference, normal));
    float angle = sample_pair.x * 6.2831853;
    vec3 radial = cos(angle) * tangent + sin(angle) * cross(normal, tangent);
    vec3 direction = radial * sqrt(sample_pair.y) + normal * sqrt(1.0 - sample_pair.y);
    float below_face = min(dot(direction, face), 0.0);
    return direction - 2.0 * below_face * face;
}

// Outside the resident volume, screen rays supply geometry and lighting
// missing from the voxel scene. Reject stale or obstructed hits.
float screen_radiance(ScreenHit hit, float support, out vec3 radiance) {
    radiance = vec3(0.0);
    vec4 surface = texelFetch(colortex3, ivec2(hit.uv * render_extent()), 0);
    vec3 face = decode_octahedral(surface.xy);
    ivec3 owner = surface_cell(camera_to_grid(hit.position), face, unpack_surface_class(surface));
    if (held_light_change(hit.position) >= 1.0 || brick_was_edited(owner)) return 0.0;
    vec3 previous_position = hit.position + camera_displacement();
    if (is_foliage(unpack_surface_id(surface))) previous_position.xz += wind_displacement(surface);
    vec2 history_uv;
    if (!previous_projection(previous_position, history_uv)) return 0.0;
    vec4 sample_data = texelFetch(colortex6, ivec2(history_uv * render_extent()), 0);
    float expected_range = length(previous_position);
    float tolerance = 0.04 + 3.0 * render_pixel_span(expected_range);
    if (sample_data.a == 0.0 || abs(abs(sample_data.a) - expected_range) > tolerance) return 0.0;
    if (sample_data.a < 0.0 && support > 0.0 && in_voxel_window(owner)) return 0.0;
    radiance = sample_data.rgb;
    return screen_edge_support(history_uv);
}

vec3 trace_irradiance(vec3 origin, vec3 direction, float skylight, WaterColumn water) {
    float support = voxel_support(origin);
    float confidence = 0.0;
    vec3 on_screen = vec3(0.0);
    if (support < 1.0) {
        ScreenHit screen;
        float screen_reach = max(length(vec3(voxel_extent)), length(origin));
        confidence = trace_screen_ray(origin, direction, screen_reach, diffuse_trace, false, screen);
        if (confidence > 0.0) {
            confidence *= screen_radiance(screen, min(support, voxel_support(screen.position)), on_screen);
            if (confidence >= 0.999) return on_screen;
        }
    }
    return mix(world_incident(origin, direction, skylight, support, water), on_screen, confidence);
}

void trace_receiver(ivec2 sample_pixel, ivec2 size, out vec3 incident_sample, out vec4 receiver_geometry) {
    incident_sample = vec3(0.0);
    receiver_geometry = vec4(0.0);
    // A single full-resolution texel owns each estimate. Fetch depth and
    // both normals at its center, even on an odd-sized render viewport.
    ivec2 pixel = receiver_pixel(sample_pixel, size);
    vec2 receiver_uv = (vec2(pixel) + 0.5) * render_pixel_uv();
    SceneHit receiver = opaque_hit(receiver_uv);
    if (!receiver.found) return;
    vec4 face_data = texelFetch(colortex3, pixel, 0);
    int material_id = unpack_surface_id(face_data);
    if (material_id == MAT_HAND || material_id == MAT_NONE) return;

    vec3 face = decode_octahedral(face_data.xy);
    vec4 material = texelFetch(colortex1, pixel, 0);
    vec3 normal = visible_normal(face, decode_octahedral(material.xy), normalize(-receiver.position));
    float range = length(receiver.position);
    vec3 origin = receiver.position + face * max(0.015, render_pixel_span(range) * 0.55);
    // This pass precedes the translucent raster. Use the same column as
    // a receiver seen through a window, once for all its diffuse samples.
    WaterColumn water = water_above(camera_to_grid(origin));
    vec2 sequence = diffuse_sample(sample_pixel);
    vec3 estimate = vec3(0.0);
    for (int index = 0; index < KV_DIFFUSE_SAMPLES; ++index) {
        vec2 sample_pair = fract(sequence + float(index) * vec2(1.0 / float(KV_DIFFUSE_SAMPLES), 0.61803399));
        vec3 direction = diffuse_direction(normal, face, sample_pair);
        estimate += trace_irradiance(origin, direction, surface_sky(material.w), water);
    }
    incident_sample = estimate / float(KV_DIFFUSE_SAMPLES);
    receiver_geometry = receiver_plane(receiver.position, face);
}

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 size = imageSize(colorimg11);
    if (!camera_ready() || any(greaterThanEqual(pixel, size))) return;
    vec3 incident;
    vec4 plane;
    trace_receiver(pixel, size, incident, plane);
    imageStore(colorimg11, pixel, vec4(incident, 1.0));
    imageStore(colorimg12, pixel, plane);
}
