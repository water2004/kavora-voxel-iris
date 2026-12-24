#include "/program/light/irradiance_grid.glsl"

// A missing half-resolution receiver falls back to the probes. Compare
// radial distances for both projections, including the edges of the screen.
uniform sampler2D colortex20;

vec4 upsample_irradiance(vec2 screen_uv, float range, vec3 normal) {
    ivec2 size = textureSize(colortex12, 0);
    vec2 texel = irradiance_texel(screen_uv, size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float tolerance = 0.035 + 3.0 * render_pixel_span(range);
    vec3 sum = vec3(0.0);
    float total = 0.0;
    for (int corner = 0; corner < 4; ++corner) {
        ivec2 offset = ivec2(corner & 1, corner >> 1);
        ivec2 pixel = clamp(base + offset, ivec2(0), size - 1);
        vec4 receiver = texelFetch(colortex20, pixel, 0);
        if (receiver.w <= 0.0) continue;
        float alignment = max(0.0, dot(octDecode(receiver.yz), normal));
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(offset));
        float weight = axis_weight.x * axis_weight.y * pow(alignment, 8.0)
                       * exp(-abs(receiver.x - range) / tolerance);
        sum += texelFetch(colortex12, pixel, 0).rgb * weight;
        total += weight;
    }
    return vec4(sum / max(total, 1e-6), KV_DIFFUSE_WEIGHT * smoothstep(0.0, 0.25, total));
}
