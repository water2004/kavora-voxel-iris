#include "/lib/core/dimensions.glsl"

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

// Returns camera-space Z (negative in front of camera) from depthtex1, or -1e5 for sky/hand.
float camera_z_at(vec2 screen_uv) {
    float depth_val = textureLod(depthtex1, sceneUV(screen_uv), 0.0).r;
    if (depth_val >= 1.0 || depth_val < 0.56) return -1e5;
    float ndc_z = depth_val * 2.0 - 1.0;
    return (gbufferProjectionInverse[2].z * ndc_z + gbufferProjectionInverse[3].z)
           / (gbufferProjectionInverse[2].w * ndc_z + gbufferProjectionInverse[3].w);
}

void main() {
    ssgi_out = vec4(0.0);
    ssgi_meta_out = vec4(0.0);
#ifdef KV_SSGI
    vec3 pos_relative_to_camera;
    if (!surfaceAt(uv, false, pos_relative_to_camera)) return;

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

    // Build an orthonormal basis around trace_normal_cam for cosine-weighted hemisphere ray sampling.
    vec3 ref_axis = abs(trace_normal_cam.z) < 0.95 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
    vec3 basis_x = normalize(cross(ref_axis, trace_normal_cam));
    vec3 basis_y = cross(trace_normal_cam, basis_x);

    vec3 ray_origin = camera_space_pos + trace_normal_cam * (0.028 + 0.004 * dist_to_camera);
    vec2 subpixel_jitter = currentJitter();
    vec3 camera_move = cameraPosition - previousCameraPosition;
    bool has_valid_history = frameCounter > 1 && length(camera_move) < 12.0;

    const int RAY_COUNT = 4;
    const int STEP_COUNT = 8;
    const float MAX_TRACE_DIST = 2.4;

    ivec2 half_px = ivec2(gl_FragCoord.xy);
    vec2 blue_rank = texelFetch(shadowRanks, half_px % textureSize(shadowRanks, 0), 0).rg;
    vec2 blue_noise =
        fract((blue_rank * 255.0 + 0.5) / 256.0 + float(frameCounter & 63) * vec2(0.75487767, 0.56984029));

    vec3 bounce_radiance = vec3(0.0);
    float occlusion_sum = 0.0;

    for (int ray_idx = 0; ray_idx < RAY_COUNT; ray_idx++) {
        float u1 = fract(blue_noise.x + float(ray_idx) * 0.25);
        float u2 = fract(blue_noise.y + float(ray_idx) * 0.61803398);
        float azimuth = u1 * 6.2831853;
        float sin_theta = sqrt(u2);
        float cos_theta = sqrt(max(0.0, 1.0 - u2));
        vec3 ray_dir_cam = basis_x * (cos(azimuth) * sin_theta) + basis_y * (sin(azimuth) * sin_theta)
                           + trace_normal_cam * cos_theta;

        float step_jitter = fract(blue_noise.x + blue_noise.y + float(ray_idx) * 0.381966);
        for (int step_idx = 0; step_idx < STEP_COUNT; step_idx++) {
            float frac = (float(step_idx) + 0.25 + 0.75 * step_jitter) / float(STEP_COUNT);
            float march_dist = mix(frac, frac * frac, 0.55) * MAX_TRACE_DIST;
            vec3 sample_cam_pos = ray_origin + ray_dir_cam * march_dist;
            if (sample_cam_pos.z >= -0.05) break;

            vec4 sample_clip = gbufferProjection * vec4(sample_cam_pos, 1.0);
            vec2 sample_uv = sample_clip.xy / max(sample_clip.w, 1e-5) * 0.5 + 0.5 + subpixel_jitter;
            if (any(lessThan(sample_uv, vec2(0.0))) || any(greaterThan(sample_uv, vec2(1.0)))) break;

            float surface_z = camera_z_at(sample_uv);
            if (surface_z < -1e4) continue;

            float depth_diff = surface_z - sample_cam_pos.z;
            float hit_thickness = 0.12 + 0.14 * march_dist + 0.015 * dist_to_camera;
            if (depth_diff > 0.016 && depth_diff < hit_thickness) {
                float dist_weight = 1.0 - smoothstep(0.55, 1.0, frac);
                occlusion_sum += dist_weight;
                if (has_valid_history) {
                    vec3 hit_cam_pos = sample_cam_pos * (surface_z / sample_cam_pos.z);
                    vec3 hit_world_pos = (gbufferModelViewInverse * vec4(hit_cam_pos, 1.0)).xyz;
                    vec3 hit_prev_pos = hit_world_pos + camera_move;
                    vec4 prev_clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(hit_prev_pos, 1.0);
                    vec2 prev_uv = prev_clip.xy / max(prev_clip.w, 1e-4) * 0.5 + 0.5;
                    if (prev_clip.w > 0.0 && all(greaterThan(prev_uv, vec2(0.0)))
                        && all(lessThan(prev_uv, vec2(1.0)))) {
                        vec4 prev_color = textureLod(colortex10, prev_uv, 0.0);
                        float prev_range = previous_surface_range(prev_uv);
                        float expected_range = length(hit_prev_pos);
                        if (prev_range > 0.0
                            && abs(prev_range - expected_range) < max(0.25, 0.18 * expected_range)) {
                            vec3 hit_radiance = max(prev_color.rgb, vec3(0.0));
                            float hit_lum = luminance(hit_radiance);
                            if (hit_lum > 1.8) hit_radiance *= 1.8 / hit_lum;
                            bounce_radiance += hit_radiance * dist_weight;
                        }
                    }
                }
                break;
            }
        }
    }

    bounce_radiance /= float(RAY_COUNT);
    occlusion_sum /= float(RAY_COUNT);
    vec4 current_ssgi = vec4(bounce_radiance * range_fade, clamp(occlusion_sum * range_fade, 0.0, 1.0));

    // World-space temporal reprojection into the dedicated half-res SSGI history (colortex19/20)
    // so moving the camera accumulates up to 16 frames without resetting to raw 4-ray noise.
    float next_sample_count = 1.0;
    vec4 resolved_ssgi = current_ssgi;
    if (has_valid_history) {
        vec3 prev_world_pos = pos_relative_to_camera + camera_move;
        vec4 prev_clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(prev_world_pos, 1.0);
        vec2 prev_uv = prev_clip.xy / max(prev_clip.w, 1e-4) * 0.5 + 0.5;
        if (prev_clip.w > 0.0 && all(greaterThan(prev_uv, vec2(0.0))) && all(lessThan(prev_uv, vec2(1.0)))) {
            ivec2 hist_size = textureSize(colortex19, 0);
            vec2 hist_texel_pos = prev_uv * vec2(hist_size) - 0.5;
            ivec2 base_px = ivec2(floor(hist_texel_pos));
            vec2 bilinear_frac = hist_texel_pos - vec2(base_px);
            float expected_range = length(prev_world_pos);
            float max_range_diff = max(0.16, (is_plant ? 0.16 : 0.07) * expected_range);
            float min_normal_dot = is_plant ? 0.35 : 0.78;

            vec4 hist_sum = vec4(0.0);
            float count_sum = 0.0;
            float weight_sum = 0.0;
            for (int oy = 0; oy <= 1; oy++) {
                for (int ox = 0; ox <= 1; ox++) {
                    ivec2 tap_px = base_px + ivec2(ox, oy);
                    if (tap_px.x < 0 || tap_px.y < 0 || tap_px.x >= hist_size.x || tap_px.y >= hist_size.y)
                        continue;
                    vec4 prev_meta = texelFetch(colortex20, tap_px, 0);
                    if (prev_meta.x <= 0.0 || prev_meta.w <= 0.0) continue;
                    float range_diff = abs(prev_meta.x - expected_range);
                    if (range_diff >= max_range_diff) continue;
                    if (dot(octDecode(prev_meta.yz), flat_face_normal) < min_normal_dot) continue;
                    float bilinear_w = (ox == 0 ? 1.0 - bilinear_frac.x : bilinear_frac.x)
                                       * (oy == 0 ? 1.0 - bilinear_frac.y : bilinear_frac.y);
                    float tap_weight = bilinear_w * (1.0 - range_diff / max_range_diff);
                    hist_sum += texelFetch(colortex19, tap_px, 0) * tap_weight;
                    count_sum += prev_meta.w * tap_weight;
                    weight_sum += tap_weight;
                }
            }
            if (weight_sum > 0.01) {
                vec4 hist_ssgi = hist_sum / weight_sum;
                float prev_count = min(count_sum / weight_sum, 16.0);
                float blend_alpha = max(1.0 / (prev_count + 1.0), 0.075);
                resolved_ssgi = mix(hist_ssgi, current_ssgi, blend_alpha);
                next_sample_count = min(prev_count + 1.0, 16.0);
            }
        }
    }

    ssgi_out = resolved_ssgi;
    ssgi_meta_out = vec4(dist_to_camera, face_meta.xy, next_sample_count);
#endif
}
