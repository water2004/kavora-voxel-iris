#include "/lib/core/view.glsl"
#include "/lib/post/local_exposure.glsl"

in vec2 uv;
uniform sampler2D colortex11;

// Second pass of the 2-pass separable Gaussian bloom blur (vertical).
// Blurs colortex11.rgb vertically into colortex12.rgb and preserves the log-luminance guide in alpha.
/* RENDERTARGETS: 12 */
layout(location = 0) out vec4 bloom_vertical_out;

void main() {
    vec4 center = textureLod(colortex11, uv, 0.0);
    vec3 blurred_light = center.rgb;
    float weight_sum = 1.0;
    float texel_height = 1.0 / float(textureSize(colortex11, 0).y);

    // This input is already half size. Bilinear sampling evaluates a
    // pair of adjacent taps with their exact relative weights.
    for (int offset = 1; offset <= bloom_radius; offset += 2) {
        float first = bloom_weight(float(offset));
        float second = offset < bloom_radius ? bloom_weight(float(offset + 1)) : 0.0;
        float weight = first + second;
        vec2 step_uv = vec2(0.0, (float(offset) + second / weight) * texel_height);
        blurred_light += weight * (textureLod(colortex11, uv - step_uv, 0.0).rgb
                                 + textureLod(colortex11, uv + step_uv, 0.0).rgb);
        weight_sum += 2.0 * weight;
    }

    bloom_vertical_out = vec4(blurred_light / weight_sum, center.a);
}
