#include "/lib/core/view.glsl"
#include "/lib/post/local_exposure.glsl"

in vec2 uv;
uniform sampler2D colortex11;

// Second pass of the 2-pass separable Gaussian bloom blur (vertical).
// Blurs colortex11.rgb vertically into colortex12.rgb and preserves the log-luminance guide in alpha.
/* RENDERTARGETS: 12 */
layout(location = 0) out vec4 bloom_vertical_out;

void main() {
    vec3 blurred_light = vec3(0.0);
    float weight_sum = 0.0;

    for (int offset = -bloom_radius_taps; offset <= bloom_radius_taps; offset++) {
        float vertical_offset = float(offset);
        float gaussian_weight = bloom_weight(vertical_offset);
        vec2 sample_uv = uv + vec2(0.0, vertical_offset * bloom_spacing_pixels / viewHeight);
        vec3 sample_rgb = textureLod(colortex11, sample_uv, 0.0).rgb;
        blurred_light += gaussian_weight * sample_rgb;
        weight_sum += gaussian_weight;
    }

    float center_log_light = textureLod(colortex11, uv, 0.0).a;
    bloom_vertical_out = vec4(blurred_light / weight_sum, center_log_light);
}
