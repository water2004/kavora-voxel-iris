#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/environment/incident_sky.glsl"
#include "/program/light/incident.glsl"
#include "/lib/light/surface_grid.glsl"
#include "/lib/surface/vegetation.glsl"

uniform sampler2D colortex1, colortex6, colortex20;
#include "/program/light/irradiance_grid.glsl"
#include "/program/light/diffuse_history.glsl"

/* RENDERTARGETS: 19,20 */
layout(location = 0) out vec4 incident_sample;
layout(location = 1) out vec4 receiver_geometry;

// Uncached receivers (models, actors and distant terrain) still use
// screen-space quadrature. Scramble each scale independently to avoid
// projecting copies of the same emitter onto a large, flat receiver.
vec2 diffuse_sample(ivec2 pixel) {
    ivec2 stratum = ivec2(0);
    for (int level = 0; level < 3; ++level) {
        ivec2 tile = pixel >> (level + 1);
        ivec2 permutation = ivec2(blue_noise_pair(tile, false) * 2.0);
        ivec2 quadrant = ((pixel >> level) ^ permutation) & 1;
        stratum = (stratum << 1) | quadrant;
    }
    return (vec2(stratum) + blue_noise_pair(pixel, temporal_sampling_enabled)) * (1.0 / 8.0);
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

// Screen rays add actors, uncaptured models and distant terrain. Inside
// the resident scene the same static wall must return the same radiance
// whether the camera could see it last frame or not.
float screen_radiance(ScreenHit hit, float support, out vec3 radiance) {
    radiance = vec3(0.0);
    vec4 surface = texelFetch(colortex3, ivec2(hit.uv * renderSize()), 0);
    vec3 face = octDecode(surface.xy);
    ivec3 owner = ivec3(floor(cellSpace(hit.position) - face * 0.026));
    if (unpackSurfaceId(surface) != MAT_ENTITY && worldContains(owner)) {
        uint kind = kind_at(owner);
        if (kind != KV_AIR && kind != KV_UNKNOWN && support >= 1.0) return 0.0;
    }
    if (held_light_change(hit.position) >= 1.0 || brick_was_edited(owner)) return 0.0;
    vec3 previous_position = hit.position + camera_displacement();
    if (isFoliage(unpackSurfaceId(surface))) previous_position.xz += wind_displacement(surface);
    vec2 history_uv;
    if (!previous_projection(previous_position, history_uv)) return 0.0;
    vec4 sample_data = texelFetch(colortex6, ivec2(history_uv * renderSize()), 0);
    float expected_range = length(previous_position);
    float tolerance = 0.04 + 3.0 * render_pixel_span(expected_range);
    if (sample_data.a == 0.0 || abs(abs(sample_data.a) - expected_range) > tolerance) return 0.0;
    if (sample_data.a < 0.0 && support > 0.0 && worldContains(owner)) return 0.0;
    radiance = sample_data.rgb;
    return screen_edge_support(history_uv);
}

vec3 trace_irradiance(vec3 origin, vec3 direction, float skylight) {
    ScreenHit screen;
    float screen_reach = max(length(vec3(extent)), length(origin));
    float confidence = screenRay(origin, direction, screen_reach, diffuse_trace, false, screen);
    float support = voxel_support(origin);
    vec3 on_screen = vec3(0.0);
    if (confidence > 0.0) {
        confidence *= screen_radiance(screen, min(support, voxel_support(screen.position)), on_screen);
        if (confidence >= 0.999) return on_screen;
    }
    return mix(world_incident(origin, direction, skylight, support), on_screen, confidence);
}

void main() {
    incident_sample = vec4(0.0);
    receiver_geometry = vec4(0.0);
    // A single full-resolution texel owns each estimate. Fetch depth and
    // both normals at its center, even on an odd-sized render viewport.
    ivec2 pixel = receiver_pixel(ivec2(gl_FragCoord.xy), textureSize(colortex20, 0));
    vec2 receiver_uv = (vec2(pixel) + 0.5) * pixelSize();
    SceneHit receiver = opaque_hit(receiver_uv);
    if (!receiver.found) return;
    vec4 face_data = texelFetch(colortex3, pixel, 0);
    int material_id = unpackSurfaceId(face_data);
    if (material_id == MAT_HAND || material_id == MAT_NONE) return;

    vec3 face = octDecode(face_data.xy);
    if (surface_coverage(receiver.position, face, material_id) >= 1.0) return;
    vec4 material = texelFetch(colortex1, pixel, 0);
    vec3 normal = visibleNormal(face, octDecode(material.xy), normalize(-receiver.position));
    float range = length(receiver.position);
    vec3 origin = receiver.position + face * max(0.015, render_pixel_span(range) * 0.55);
    vec2 sequence = diffuse_sample(ivec2(gl_FragCoord.xy));
    uint lamp_sequence = lamp_seed(ivec2(gl_FragCoord.xy), uint(frameCounter));
    vec3 estimate = vec3(0.0);
    for (int index = 0; index < KV_DIFFUSE_SAMPLES; ++index) {
        vec2 sample_pair = fract(sequence + float(index) * vec2(1.0 / float(KV_DIFFUSE_SAMPLES), 0.61803399));
        vec3 direction = diffuse_direction(normal, face, sample_pair);
        vec3 incoming = trace_irradiance(origin, direction, material.w);
        incoming += sample_remote_lamps(origin, normal, face, lamp_sequence);
        estimate += incoming;
    }
    incident_sample = vec4(estimate / float(KV_DIFFUSE_SAMPLES), 1.0);
    receiver_geometry = receiver_plane(receiver.position, face);
}
