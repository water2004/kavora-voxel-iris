#include "/lib/core/view.glsl"

in vec2 uv;
uniform sampler2D colortex20;
layout(location = 0) out vec4 filtered_irradiance;

// Only the narrow kernel feeds back into temporal history. The second
// pass reduces residual variance without accumulating a wide blur.
#ifdef DIFFUSE_FINAL_FILTER
/* RENDERTARGETS: 12 */
uniform sampler2D colortex19;
const int stride = 2;
vec4 irradiance_at(ivec2 pixel) {
    return texelFetch(colortex19, pixel, 0);
}
#else
/* RENDERTARGETS: 19 */
uniform sampler2D colortex12;
const int stride = 1;
vec4 irradiance_at(ivec2 pixel) {
    return texelFetch(colortex12, pixel, 0);
}
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec4 receiver = texelFetch(colortex20, pixel, 0);
    vec4 center = irradiance_at(pixel);
    filtered_irradiance = center;
    if (receiver.w <= 0.0) return;
    vec3 normal = octDecode(receiver.yz);
    float mean = luminance(center.rgb);
    float variance = max(0.0, center.a - mean * mean);
    float uncertainty = sqrt(variance / receiver.w);
    float tolerance = 0.01 + 0.15 * mean + 3.0 * uncertainty;
    float depth_scale = 0.04 + 4.0 * float(stride) * render_pixel_span(receiver.x);
    ivec2 size = textureSize(colortex20, 0);
    vec4 sum = center;
    float total = 1.0;
    for (int row = -1; row <= 1; ++row) {
        for (int column = -1; column <= 1; ++column) {
            if (column == 0 && row == 0) continue;
            ivec2 neighbor = pixel + stride * ivec2(column, row);
            if (any(greaterThanEqual(uvec2(neighbor), uvec2(size)))) continue;
            vec4 metadata = texelFetch(colortex20, neighbor, 0);
            if (metadata.w <= 0.0) continue;
            float alignment = max(0.0, dot(octDecode(metadata.yz), normal));
            float separation = abs(metadata.x - receiver.x) / depth_scale;
            vec4 sample_light = irradiance_at(neighbor);
            float contrast = abs(luminance(sample_light.rgb) - mean) / tolerance;
            float edge_stop = smoothstep(1.0, 6.0, min(receiver.w, metadata.w));
            float kernel = column != 0 && row != 0 ? 0.5 : 0.75;
            float weight = kernel * pow(alignment, 8.0) * exp(-separation - contrast * edge_stop);
            sum += sample_light * weight;
            total += weight;
        }
    }
    filtered_irradiance = sum / total;
}
