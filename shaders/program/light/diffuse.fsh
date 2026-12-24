#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/environment/incident_sky.glsl"

uniform sampler2D colortex1, colortex6, colortex19, colortex20;
#include "/program/light/diffuse_history.glsl"

/* RENDERTARGETS: 19,20 */
layout(location = 0) out vec4 irradiance_and_moment;
layout(location = 1) out vec4 receiver_history;

// Neighbouring pixels and successive frames both subdivide the cosine
// hemisphere. Shuffle the four quadrants separately for each group. A
// shared permutation across a whole tile draws stripes on static walls.
ivec2 quadrant(ivec2 pixel, int frame, int scale) {
    ivec2 group = pixel >> (scale + 1);
    ivec2 shuffle = ivec2(blue_noise_pair(group, false) * 2.0);
    ivec2 phase = ivec2(frame, frame >> 1) >> (2 * scale);
    return ((pixel >> scale) ^ shuffle ^ phase) & 1;
}

vec2 diffuse_sample(ivec2 pixel) {
    // Read the index from coarse to fine. Each aligned 2x2, 4x4 and
    // 8x8 patch visits each stratum of its own size exactly once.
    ivec2 strata = (quadrant(pixel, frameCounter, 0) << 2) | (quadrant(pixel, frameCounter, 1).yx << 1)
                   | quadrant(pixel, frameCounter, 2);
    return (vec2(strata) + blue_noise_pair(pixel, true)) / 8.0;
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

// A screen hit can use the previous unfogged opaque radiance only if the same
// surface was in view. On disocclusion let the world query decide visibility.
float screen_radiance(ScreenHit hit, float support, out vec3 radiance) {
    radiance = vec3(0.0);
    vec3 face = octDecode(texelFetch(colortex3, ivec2(hit.uv * renderSize()), 0).xy);
    if (lighting_change(hit.position, face) >= 1.0) return 0.0;
    vec3 previous_position = hit.position + camera_displacement();
    vec2 history_uv;
    if (!previous_projection(previous_position, history_uv)) return 0.0;
    vec4 sample_data = texelFetch(colortex6, ivec2(history_uv * renderSize()), 0);
    float expected_range = length(previous_position);
    float tolerance = 0.04 + 3.0 * render_pixel_span(expected_range);
    if (sample_data.a == 0.0 || abs(abs(sample_data.a) - expected_range) > tolerance) return 0.0;
    if (sample_data.a < 0.0 && support > 0.0 && worldContains(ivec3(floor(cellSpace(hit.position)))))
        return 0.0;
    radiance = sample_data.rgb;
    return incoming_support(hit.uv, history_uv);
}

// The grid moves by eight blocks. Blend over one scroll step inside its
// guaranteed footprint so a scroll cannot change a ray's support abruptly.
float voxel_support(vec3 position) {
    vec3 room = vec3(extent) * 0.5 - 4.0 - abs(position);
    return smoothstep(0.0, 8.0, min(room.x, min(room.y, room.z)));
}

#include "/program/light/sample_lamps.glsl"

// The environment texture contains clouds but no solar disc. Direct sunlight
// has its own shadow query. Below the horizon use the distant ground estimate.
vec3 diffuse_boundary(vec3 direction, float skylight, float sky_escape) {
    if (is_nether) return vec3(0.0);
    vec3 dome = environment_sample(direction).rgb * KV_SKY;
    if (is_end) return dome;
    vec3 ground = ambientSky(vec3(0.0, -1.0, 0.0), skylight);
    // A ray that escapes the top of the captured scene already accounted
    // for the window or canopy. The lightmap estimates unresolved visibility.
    float access = mix(skylight * skylight, 1.0, sky_escape * smoothstep(0.0, 0.33, skylight));
    return mix(ground, dome * skyReturn(viewerClimate()) * access,
               smoothstep(-0.12, 0.12, direction.y));
}

vec3 trace_irradiance(vec3 origin, vec3 direction, float skylight) {
    ScreenHit screen;
    float screen_reach = max(length(vec3(extent)), length(origin));
    float confidence = screenRay(origin, direction, screen_reach, diffuse_trace, false, screen);
    float support = voxel_support(origin);
    vec3 on_screen = vec3(0.0);
    if (confidence > 0.0) {
        confidence *= screen_radiance(screen, support, on_screen);
        if (confidence >= 0.999) return on_screen;
    }

    vec3 transmission = vec3(1.0);
    float sky_escape = 0.0;
    if (support > 0.0) {
        OpticalHit hit;
        if (traceWorld(origin, direction, length(vec3(extent)), hit, transmission)) {
            float weight = min(support, voxel_support(hit.point));
            Shading shaded = shade_hit(hit, direction, 0.0);
            vec3 outgoing = shaded.outgoing;
            if (indexed_lamp(hit.cell.x)) outgoing -= shaded.emitted;
            vec3 incoming = transmission * outgoing;
            if (weight < 1.0) incoming = mix(diffuse_boundary(direction, skylight, 0.0), incoming, weight);
            return mix(incoming, on_screen, confidence);
        }
        vec3 room = vec3(extent) * 0.5 - sign(direction) * origin;
        vec3 distance_to_edge = room / max(abs(direction), vec3(1e-6));
        if (direction.y > 0.0 && distance_to_edge.y < min(distance_to_edge.x, distance_to_edge.z))
            sky_escape = support;
    }
    vec3 environment = diffuse_boundary(direction, skylight, sky_escape);
    return mix(mix(vec3(1.0), transmission, support) * environment, on_screen, confidence);
}

void main() {
    irradiance_and_moment = vec4(0.0);
    receiver_history = vec4(0.0);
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
    vec4 material = texelFetch(colortex1, pixel, 0);
    vec3 normal = visibleNormal(face, octDecode(material.xy), normalize(-receiver.position));
    float range = length(receiver.position);
    vec3 origin = receiver.position + face * max(0.015, render_pixel_span(range) * 0.55);
    vec2 sequence = diffuse_sample(ivec2(gl_FragCoord.xy));
    uint lamp_sequence = lamp_seed(ivec2(gl_FragCoord.xy));
    vec4 estimate = vec4(0.0);
    for (int index = 0; index < KV_DIFFUSE_SAMPLES; ++index) {
        vec2 sample_pair = fract(sequence + float(index) * vec2(1.0 / float(KV_DIFFUSE_SAMPLES), 0.61803399));
        vec3 direction = diffuse_direction(normal, face, sample_pair);
        vec3 incoming = trace_irradiance(origin, direction, material.w);
        incoming += sample_remote_lamps(origin, normal, face, lamp_sequence);
        // The trace of the RGB covariance needs just one second moment.
        // A saturated blue sample can have very low display luminance.
        estimate += vec4(incoming, dot(incoming, incoming));
    }
    estimate /= float(KV_DIFFUSE_SAMPLES);
    float history_length;
    irradiance_and_moment =
        accumulate_irradiance(receiver_uv, receiver.position, face, material_id, estimate, history_length);
    receiver_history = receiver_plane(receiver.position, face, history_length);
}
