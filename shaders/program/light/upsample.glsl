// Depth- and normal-aware bilateral upsample from half-resolution SSGI (colortex12) to full resolution.
vec4 upsample_ssgi(vec2 screen_uv, float dist_to_camera, vec3 flat_face_normal, bool is_plant) {
    if (dist_to_camera > 45.0) return vec4(0.0);
    vec2 half_res_size = vec2(textureSize(colortex12, 0));
    ivec2 full_res_size = ivec2(renderSize());
    vec2 half_texel_pos = screen_uv * half_res_size - 0.5;
    vec2 base_uv = (floor(half_texel_pos) + 0.5) / half_res_size;
    vec2 uv_step = 1.0 / half_res_size;
    float depth_sensitivity = 1.0 / max(0.06, (is_plant ? 0.12 : 0.06) * dist_to_camera);

    float inv_proj_zz = gbufferProjectionInverse[2].z, inv_proj_wz = gbufferProjectionInverse[3].z;
    float inv_proj_zw = gbufferProjectionInverse[2].w, inv_proj_ww = gbufferProjectionInverse[3].w;

    vec4 weighted_sum = vec4(0.0);
    float total_weight = 0.0;
    for (int offset_y = 0; offset_y <= 1; offset_y++) {
        for (int offset_x = 0; offset_x <= 1; offset_x++) {
            vec2 sample_uv = clamp(base_uv + vec2(float(offset_x), float(offset_y)) * uv_step, uv_step * 0.5,
                                   1.0 - uv_step * 0.5);
            float depth_val = textureLod(depthtex1, sceneUV(sample_uv), 0.0).r;
            if (depth_val >= 1.0) continue;
            float ndc_z = depth_val * 2.0 - 1.0;
            float sample_dist = -(inv_proj_zz * ndc_z + inv_proj_wz) / (inv_proj_zw * ndc_z + inv_proj_ww);
            ivec2 full_px = clamp(ivec2(sample_uv * vec2(full_res_size)), ivec2(0), full_res_size - 1);
            vec3 sample_normal = octDecode(texelFetch(colortex3, full_px, 0).xy);
            float normal_dot = max(0.0, dot(sample_normal, flat_face_normal));
            float normal_weight = is_plant ? (0.5 + 0.5 * normal_dot) : pow(normal_dot, 8.0);
            float sample_weight = exp(-abs(sample_dist - dist_to_camera) * depth_sensitivity) * normal_weight;
            weighted_sum += textureLod(colortex12, sample_uv, 0.0) * sample_weight;
            total_weight += sample_weight;
        }
    }
    return total_weight > 1e-4 ? weighted_sum / total_weight : textureLod(colortex12, screen_uv, 0.0);
}
