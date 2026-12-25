#include "/program/light/irradiance_grid.glsl"

// Apply the same plane test as the angular gather. Keep fine shading normals
// separate from the geometric test so relief never splits a flat wall.
uniform sampler2D colortex20;

vec4 upsample_irradiance(vec2 screen_uv, vec3 position, vec3 face, vec3 normal) {
    ivec2 size = textureSize(colortex12, 0);
    vec2 texel = irradiance_texel(screen_uv, size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float span = render_pixel_span(length(position));
    vec4 sum = vec4(0.0);
    for (int corner = 0; corner < 4; ++corner) {
        ivec2 offset = ivec2(corner & 1, corner >> 1);
        ivec2 pixel = clamp(base + offset, ivec2(0), size - 1);
        vec4 receiver = texelFetch(colortex20, pixel, 0);
        float support = plane_weight(receiver, position, face, span);
        if (support <= 0.0) continue;
        vec3 neighbor_normal = octDecode(texelFetch(colortex1, receiver_pixel(pixel, size), 0).xy);
        float alignment = max(0.0, dot(neighbor_normal, normal));
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(offset));
        float weight = axis_weight.x * axis_weight.y * (0.25 + 0.75 * pow(alignment, 8.0)) * support;
        sum += texelFetch(colortex12, pixel, 0) * weight;
    }
    return sum;
}
