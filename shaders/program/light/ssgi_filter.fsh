#include "/lib/core/dimensions.glsl"

in vec2 uv;
uniform sampler2D colortex3, colortex20;

// Two-pass edge-preserving A-Trous bilateral denoiser for half-resolution SSGI:
//   Pass 1 (stride 1): colortex12 -> colortex19 (also updates persistent temporal history)
//   Pass 2 (stride 2): colortex19 -> colortex12 (consumed by deferred lighting)
#ifndef SSGI_FILTER_STRIDE
#define SSGI_FILTER_STRIDE 1.0
uniform sampler2D colortex12;
/* RENDERTARGETS: 19 */
#define SSGI_IN colortex12
#else
uniform sampler2D colortex19;
/* RENDERTARGETS: 12 */
#define SSGI_IN colortex19
#endif

layout(location = 0) out vec4 filtered_ssgi_out;

// Returns positive linear distance along the camera -Z axis from depthtex1.
float linear_depth_at(vec2 screen_uv) {
    float depth_val = textureLod(depthtex1, sceneUV(screen_uv), 0.0).r;
    if (depth_val >= 1.0) return 1e5;
    float ndc_z = depth_val * 2.0 - 1.0;
    return -(gbufferProjectionInverse[2].z * ndc_z + gbufferProjectionInverse[3].z)
           / (gbufferProjectionInverse[2].w * ndc_z + gbufferProjectionInverse[3].w);
}

void main() {
    if (!enable_screen_gi) {
        filtered_ssgi_out = vec4(0.0);
        return;
    }
    vec4 center_ssgi = textureLod(SSGI_IN, uv, 0.0);
    float center_depth = linear_depth_at(uv);
    if (center_depth > 48.0) {
        filtered_ssgi_out = center_ssgi;
        return;
    }

    ivec2 full_res_size = ivec2(renderSize());
    ivec2 center_px = clamp(ivec2(uv * vec2(full_res_size)), ivec2(0), full_res_size - 1);
    vec4 center_meta = texelFetch(colortex3, center_px, 0);
    bool center_is_plant = isFoliage(unpackSurfaceId(center_meta));
    vec3 center_normal = octDecode(center_meta.xy);

    // Newly disoccluded pixels (low history count) get gentler edge stopping for cleaner denoising.
    float history_count = textureLod(colortex20, uv, 0.0).w;
    float freshness = 1.0 - smoothstep(1.0, 6.0, history_count);

    vec2 half_uv_step = 1.0 / vec2(textureSize(SSGI_IN, 0));
    float depth_sensitivity = 1.0 / max(0.06, (center_is_plant ? 0.12 : mix(0.05, 0.09, freshness)) * center_depth);
    float normal_sharpness = mix(12.0, 6.0, freshness);

    vec4 weighted_sum = center_ssgi;
    float total_weight = 1.0;
    for (int offset_y = -1; offset_y <= 1; offset_y++) {
        for (int offset_x = -1; offset_x <= 1; offset_x++) {
            if (offset_x == 0 && offset_y == 0) continue;
            vec2 sample_uv = uv + vec2(float(offset_x), float(offset_y)) * half_uv_step * SSGI_FILTER_STRIDE;
            if (any(lessThan(sample_uv, vec2(0.0))) || any(greaterThan(sample_uv, vec2(1.0)))) continue;

            float sample_depth = linear_depth_at(sample_uv);
            float depth_weight = exp(-abs(sample_depth - center_depth) * depth_sensitivity);

            ivec2 sample_px = clamp(ivec2(sample_uv * vec2(full_res_size)), ivec2(0), full_res_size - 1);
            vec4 sample_meta = texelFetch(colortex3, sample_px, 0);
            bool sample_is_plant = isFoliage(unpackSurfaceId(sample_meta));
            vec3 sample_normal = octDecode(sample_meta.xy);

            float normal_dot = max(0.0, dot(sample_normal, center_normal));
            float normal_weight = center_is_plant
                                      ? (sample_is_plant ? (0.55 + 0.45 * normal_dot) : (0.35 + 0.35 * normal_dot))
                                      : pow(normal_dot, normal_sharpness);
            float spatial_weight = (offset_x != 0 && offset_y != 0) ? 0.5 : 0.75;
            float tap_weight = spatial_weight * depth_weight * normal_weight;
            if (tap_weight < 1e-4) continue;

            weighted_sum += textureLod(SSGI_IN, sample_uv, 0.0) * tap_weight;
            total_weight += tap_weight;
        }
    }
    filtered_ssgi_out = weighted_sum / total_weight;
}
