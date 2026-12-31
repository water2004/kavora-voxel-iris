#include "/lib/core/view.glsl"
#include "/lib/post/local_exposure.glsl"

in vec2 uv;
#include "/lib/post/resolved.glsl"

// First pass of the 2-pass separable Gaussian bloom blur (horizontal).
// Extracts high-intensity bloom flux from the resolved scene, blurs horizontally into colortex11.rgb,
// and stores the center pixel's log-luminance guide in colortex11.a for local exposure.
/* RENDERTARGETS: 11 */
layout(location = 0) out vec4 bloom_horizontal_out;

void main() {
    vec3 center = resolved_radiance(uv);
    vec3 blurred_light = bloom_flux(center);
    float weight_sum = 1.0;
    float texel_width = 2.0 / viewWidth;
    for (int offset = 1; offset <= bloom_radius; ++offset) {
        float weight = bloom_weight(float(offset));
        vec2 step_uv = vec2(float(offset) * texel_width, 0.0);
        blurred_light += weight * (bloom_flux(resolved_radiance(uv - step_uv))
                                 + bloom_flux(resolved_radiance(uv + step_uv)));
        weight_sum += 2.0 * weight;
    }

    bloom_horizontal_out = vec4(blurred_light / weight_sum, log_luminance(center));
}
