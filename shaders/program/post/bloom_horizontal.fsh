#include "/lib/core/view.glsl"
#include "/lib/post/local_exposure.glsl"

in vec2 uv;
uniform sampler2D colortex10;

// First pass of the 2-pass separable Gaussian bloom blur (horizontal).
// Extracts high-intensity bloom flux from colortex10, blurs horizontally into colortex11.rgb,
// and stores the center pixel's log-luminance guide in colortex11.a for local exposure.
/* RENDERTARGETS: 11 */
layout(location = 0) out vec4 bloom_horizontal_out;

void main() {
    vec3 blurred_light = vec3(0.0);
    float weight_sum = 0.0;
    float center_log_light = 0.0;

    for (int offset = -bloom_radius_taps; offset <= bloom_radius_taps; offset++) {
        float horizontal_offset = float(offset);
        float gaussian_weight = bloom_weight(horizontal_offset);
        vec2 sample_uv = uv + vec2(horizontal_offset * bloom_spacing_pixels / viewWidth, 0.0);
        vec3 sample_rgb = textureLod(colortex10, sample_uv, 0.0).rgb;
        if (offset == 0) center_log_light = log_luminance(sample_rgb);
        blurred_light += gaussian_weight * bloom_flux(sample_rgb);
        weight_sum += gaussian_weight;
    }

    bloom_horizontal_out = vec4(blurred_light / weight_sum, center_log_light);
}
