#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"

in vec2 uv;
// Inputs:
//   colortex3:   flat face normals & material_id
//   colortex10:  previous frame's resolved HDR color (source of indirect bounce light)
//   colortex19:  previous frame's temporally accumulated half-res SSGI (rgb = bounce, a = occlusion)
//   colortex20:  previous frame's half-res SSGI metadata (x = distance, yz = oct normal, w = sample count)
//   shadowRanks: blue-noise rank texture for low-discrepancy ray jitter
uniform sampler2D colortex3, colortex10, colortex19, colortex20, shadowRanks;
#include "/lib/temporal/history.glsl"
// External upscalers own all four channels of colortex10.
#ifdef KV_UPSCALE
uniform sampler2D colortex18;
float previous_surface_range(vec2 screen_uv) {
    return nearest_history(colortex18, screen_uv).r;
}
#else
float previous_surface_range(vec2 screen_uv) {
    return nearest_history(colortex10, screen_uv).a;
}
#endif

// Half-resolution SSGI outputs:
//   colortex12 (ssgi_out):      rgb = short-range color bounce, a = screen-space occlusion [0, 1]
//   colortex20 (ssgi_meta_out): x = distance, yz = oct face normal, w = accumulated frame count
/* RENDERTARGETS: 12,20 */
layout(location = 0) out vec4 ssgi_out;
layout(location = 1) out vec4 ssgi_meta_out;

// Reject a ray hit when its old pixel belonged to a different surface.
// Limit very bright hits before they feed back into the next frame.
vec3 previous_hit_radiance(vec3 hit_position, vec3 camera_move) {
    vec3 eye_offset = (gbufferModelViewInverse * vec4(hit_position, 1.0)).xyz;
    vec3 previous_offset = eye_offset + camera_move;
    vec4 clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(previous_offset, 1.0);
    if (clip.w <= 0.0) return vec3(0.0);
    vec2 previous_uv = clip.xy / max(clip.w, 1e-4) * 0.5 + 0.5;
    if (any(lessThanEqual(previous_uv, vec2(0.0))) || any(greaterThanEqual(previous_uv, vec2(1.0))))
        return vec3(0.0);
    float stored_range = previous_surface_range(previous_uv);
    float expected_range = length(previous_offset);
    if (stored_range <= 0.0 || abs(stored_range - expected_range) >= max(0.25, 0.18 * expected_range))
        return vec3(0.0);

    vec3 radiance = max(textureLod(colortex10, previous_uv, 0.0).rgb, vec3(0.0));
    float brightness = luminance(radiance);
    if (brightness > 1.8) radiance *= 1.8 / brightness;
    return radiance;
}

vec4 accumulate_bounce(vec4 current_ssgi, vec3 pos_relative_to_camera, vec3 camera_move, vec3 flat_face_normal,
                       bool is_plant, bool has_valid_history, out float next_sample_count) {
    // World-space temporal reprojection into the dedicated half-res SSGI history (colortex19/20)
    // so moving the camera accumulates up to 16 frames without resetting to raw 4-ray noise.
    next_sample_count = 1.0;
    vec4 resolved_ssgi = current_ssgi;
    if (has_valid_history) {
        vec3 prev_world_pos = pos_relative_to_camera + camera_move;
        vec4 previous_clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(prev_world_pos, 1.0);
        vec2 previous_uv = previous_clip.xy / max(previous_clip.w, 1e-4) * 0.5 + 0.5;
        if (previous_clip.w > 0.0 && all(greaterThan(previous_uv, vec2(0.0)))
            && all(lessThan(previous_uv, vec2(1.0)))) {
            ivec2 history_size = textureSize(colortex19, 0);
            vec2 history_texel_position = previous_uv * vec2(history_size) - 0.5;
            ivec2 base_px = ivec2(floor(history_texel_position));
            vec2 texel_fraction = history_texel_position - vec2(base_px);
            float expected_range = length(prev_world_pos);
            float max_range_diff = max(0.16, (is_plant ? 0.16 : 0.07) * expected_range);
            float min_normal_dot = is_plant ? 0.35 : 0.78;

            vec4 history_sum = vec4(0.0);
            float count_sum = 0.0;
            float weight_sum = 0.0;
            for (int offset_y = 0; offset_y <= 1; offset_y++) {
                for (int offset_x = 0; offset_x <= 1; offset_x++) {
                    ivec2 tap_px = base_px + ivec2(offset_x, offset_y);
                    if (tap_px.x < 0 || tap_px.y < 0 || tap_px.x >= history_size.x || tap_px.y >= history_size.y)
                        continue;
                    vec4 previous_metadata = texelFetch(colortex20, tap_px, 0);
                    if (previous_metadata.x <= 0.0 || previous_metadata.w <= 0.0) continue;
                    float range_diff = abs(previous_metadata.x - expected_range);
                    if (range_diff >= max_range_diff) continue;
                    if (dot(octDecode(previous_metadata.yz), flat_face_normal) < min_normal_dot) continue;
                    float bilinear_weight = (offset_x == 0 ? 1.0 - texel_fraction.x : texel_fraction.x)
                                            * (offset_y == 0 ? 1.0 - texel_fraction.y : texel_fraction.y);
                    float tap_weight = bilinear_weight * (1.0 - range_diff / max_range_diff);
                    history_sum += texelFetch(colortex19, tap_px, 0) * tap_weight;
                    count_sum += previous_metadata.w * tap_weight;
                    weight_sum += tap_weight;
                }
            }
            if (weight_sum > 0.01) {
                vec4 history_ssgi = history_sum / weight_sum;
                float previous_count = min(count_sum / weight_sum, 16.0);
                float blend_alpha = max(1.0 / (previous_count + 1.0), 0.075);
                resolved_ssgi = mix(history_ssgi, current_ssgi, blend_alpha);
                next_sample_count = min(previous_count + 1.0, 16.0);
            }
        }
    }

    return resolved_ssgi;
}

// Return a distance weight of zero on a miss. A valid hit also occludes
// the receiver when there is no previous frame to supply bounced light.
float trace_bounce(vec3 ray_origin, vec3 ray_dir_cam, float dist_to_camera, float step_jitter,
                   out vec3 hit_position) {
    const int TRACE_STEPS = 8;
    const float MAX_TRACE_DIST = 2.4;
    vec2 subpixel_jitter = currentJitter();
    hit_position = vec3(0.0);
    for (int step_index = 0; step_index < TRACE_STEPS; step_index++) {
        float step_fraction = (float(step_index) + 0.25 + 0.75 * step_jitter) / float(TRACE_STEPS);
        float march_dist = mix(step_fraction, step_fraction * step_fraction, 0.55) * MAX_TRACE_DIST;
        vec3 sample_cam_pos = ray_origin + ray_dir_cam * march_dist;
        if (sample_cam_pos.z >= -0.05) break;

        vec4 sample_clip = gbufferProjection * vec4(sample_cam_pos, 1.0);
        vec2 sample_uv = sample_clip.xy / max(sample_clip.w, 1e-5) * 0.5 + 0.5 + subpixel_jitter;
        if (any(lessThan(sample_uv, vec2(0.0))) || any(greaterThan(sample_uv, vec2(1.0)))) break;

        float surface_z;
        if (!opaque_trace_depth(sample_uv, surface_z) || surface_z < -1e4) continue;

        float depth_diff = surface_z - sample_cam_pos.z;
        float hit_thickness = 0.12 + 0.14 * march_dist + 0.015 * dist_to_camera;
        if (depth_diff > 0.016 && depth_diff < hit_thickness) {
            float dist_weight = 1.0 - smoothstep(0.55, 1.0, step_fraction);
            hit_position = sample_cam_pos * (surface_z / sample_cam_pos.z);
            return dist_weight;
        }
    }
    return 0.0;
}

vec4 gather_bounce(vec3 camera_space_pos, vec3 trace_normal_cam, float dist_to_camera, vec3 camera_move,
                   bool has_valid_history, float range_fade) {
    // Build an orthonormal basis around trace_normal_cam for cosine-weighted hemisphere ray sampling.
    vec3 ref_axis = abs(trace_normal_cam.z) < 0.95 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
    vec3 basis_x = normalize(cross(ref_axis, trace_normal_cam));
    vec3 basis_y = cross(trace_normal_cam, basis_x);

    vec3 ray_origin = camera_space_pos + trace_normal_cam * (0.028 + 0.004 * dist_to_camera);
    const int RAY_COUNT = 4;

    ivec2 half_px = ivec2(gl_FragCoord.xy);
    vec2 blue_rank = texelFetch(shadowRanks, half_px % textureSize(shadowRanks, 0), 0).rg;
    vec2 blue_noise =
        fract((blue_rank * 255.0 + 0.5) / 256.0 + float(frameCounter & 63) * vec2(0.75487767, 0.56984029));

    vec3 bounce_radiance = vec3(0.0);
    float occlusion_sum = 0.0;

    for (int ray_index = 0; ray_index < RAY_COUNT; ray_index++) {
        float azimuth_sample = fract(blue_noise.x + float(ray_index) / float(RAY_COUNT));
        float radial_sample = fract(blue_noise.y + float(ray_index) * 0.61803398);
        float azimuth = azimuth_sample * 6.2831853;
        float sin_theta = sqrt(radial_sample);
        float cos_theta = sqrt(max(0.0, 1.0 - radial_sample));
        vec3 ray_dir_cam = basis_x * (cos(azimuth) * sin_theta) + basis_y * (sin(azimuth) * sin_theta)
                           + trace_normal_cam * cos_theta;

        float step_jitter = fract(blue_noise.x + blue_noise.y + float(ray_index) * 0.381966);
        vec3 hit_position;
        float hit_weight = trace_bounce(ray_origin, ray_dir_cam, dist_to_camera, step_jitter, hit_position);
        occlusion_sum += hit_weight;
        if (has_valid_history && hit_weight > 0.0)
            bounce_radiance += previous_hit_radiance(hit_position, camera_move) * hit_weight;
    }

    bounce_radiance /= float(RAY_COUNT);
    occlusion_sum /= float(RAY_COUNT);
    return vec4(bounce_radiance * range_fade, clamp(occlusion_sum * range_fade, 0.0, 1.0));
}

void main() {
    ssgi_out = vec4(0.0);
    ssgi_meta_out = vec4(0.0);
    if (!enable_screen_gi) return;
    SceneHit opaque = opaque_hit(uv);
    if (!opaque.found) return;
    vec3 pos_relative_to_camera = opaque.position;

    ivec2 full_res_size = ivec2(renderSize());
    ivec2 full_px = clamp(ivec2(uv * vec2(full_res_size)), ivec2(0), full_res_size - 1);
    vec4 face_meta = texelFetch(colortex3, full_px, 0);
    int material_id = unpackSurfaceId(face_meta);
    if (material_id == MAT_HAND) return;
    bool is_plant = isFoliage(material_id);

    float dist_to_camera = length(pos_relative_to_camera);
    float range_fade = 1.0 - smoothstep(28.0, 44.0, dist_to_camera);
    if (range_fade <= 0.0) return;

    // Trace in the flat geometric face hemisphere so normal-map bumps don't break spatial filtering.
    // Bias thin foliage upward so crossed grass blades gather smooth omnidirectional bounce.
    vec3 flat_face_normal = octDecode(face_meta.xy);
    vec3 trace_normal_world =
        is_plant ? safeUnit(mix(flat_face_normal, vec3(0.0, 1.0, 0.0), 0.65)) : flat_face_normal;
    vec3 camera_space_pos = (gbufferModelView * vec4(pos_relative_to_camera, 1.0)).xyz;
    vec3 trace_normal_cam = safeUnit(mat3(gbufferModelView) * trace_normal_world);

    vec3 camera_move = cameraPosition - previousCameraPosition;
    bool has_valid_history = frameCounter > 1 && length(camera_move) < 12.0;
    vec4 current_ssgi = gather_bounce(camera_space_pos, trace_normal_cam, dist_to_camera, camera_move,
                                      has_valid_history, range_fade);
    float next_sample_count;
    ssgi_out = accumulate_bounce(current_ssgi, pos_relative_to_camera, camera_move, flat_face_normal, is_plant,
                                 has_valid_history, next_sample_count);
    ssgi_meta_out = vec4(dist_to_camera, face_meta.xy, next_sample_count);
}
