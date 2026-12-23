#ifndef KV_SCREEN_TRACE
#define KV_SCREEN_TRACE
#include "/lib/core/view.glsl"

// Short-range screen-space contact shadow ray march along a local light ray using depthtex1.
// Catches fine sub-voxel geometry (grass blades, flowers, fences, modded shapes)
// uniformly for all local lights without per-block special cases.
float screenContactShadow(vec3 pos_relative_to_camera, vec3 face_normal, vec3 dir_to_light, float max_trace_dist) {
    if (!enable_contact_shadows) return 1.0;
    float dist_to_camera = length(pos_relative_to_camera);
    float range_fade = 1.0 - smoothstep(18.0, 28.0, dist_to_camera);
    if (range_fade <= 0.0 || max_trace_dist <= 0.06) return 1.0;

    vec3 camera_space_pos = (gbufferModelView * vec4(pos_relative_to_camera, 1.0)).xyz;
    vec3 ray_dir_cam = mat3(gbufferModelView) * dir_to_light;
    vec3 normal_cam = mat3(gbufferModelView) * face_normal;
    vec3 ray_origin = camera_space_pos + normal_cam * (0.004 + 0.001 * dist_to_camera);

    const int STEP_COUNT = 10;
    float step_jitter = hash12(gl_FragCoord.xy + float(frameCounter & 63) * vec2(17.13, 31.71));
    vec2 subpixel_jitter = currentJitter();

    for (int step_idx = 0; step_idx < STEP_COUNT; step_idx++) {
        float step_fraction = (float(step_idx) + 0.25 + 0.75 * step_jitter) / float(STEP_COUNT);
        float march_dist = mix(step_fraction, step_fraction * step_fraction, 0.45) * max_trace_dist;
        vec3 sample_cam_pos = ray_origin + ray_dir_cam * march_dist;
        if (sample_cam_pos.z >= -0.05) break;

        vec4 sample_clip = gbufferProjection * vec4(sample_cam_pos, 1.0);
        vec2 sample_uv = sample_clip.xy / max(sample_clip.w, 1e-5) * 0.5 + 0.5 + subpixel_jitter;
        if (any(lessThan(sample_uv, vec2(0.0))) || any(greaterThan(sample_uv, vec2(1.0)))) break;

        float surface_z;
        if (!opaque_trace_depth(sample_uv, surface_z)) continue;
        float depth_diff = surface_z - sample_cam_pos.z;
        float hit_thickness = 0.09 + 0.06 * march_dist + 0.01 * dist_to_camera;
        if (depth_diff > 0.006 && depth_diff < hit_thickness) {
            float edge_fade = 1.0 - smoothstep(0.7, 1.0, step_fraction);
            return 1.0 - range_fade * edge_fade;
        }
    }
    return 1.0;
}
#endif
