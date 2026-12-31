#include "/program/light/irradiance_grid.glsl"

// Use the same plane test as the denoiser. Keep fine shading normals
// separate from the geometric test so relief never splits a flat wall.
uniform sampler2D colortex20;

vec4 upsample_irradiance(ivec2 surface_pixel, vec3 position, vec3 face, vec3 normal) {
    ivec2 size = textureSize(colortex12, 0);
    vec2 texel = irradiance_texel(vec2(surface_pixel) + 0.5, size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float span = render_pixel_span(length(position));
    vec4 sum = vec4(0.0);
    float plane_support = 0.0;
    for (int corner = 0; corner < 4; ++corner) {
        ivec2 offset = ivec2(corner & 1, corner >> 1);
        ivec2 pixel = clamp(base + offset, ivec2(0), size - 1);
        vec4 receiver = texelFetch(colortex20, pixel, 0);
        float support = plane_weight(receiver, position, face, span);
        if (support <= 0.0) continue;
        vec3 neighbor_normal = decode_octahedral(texelFetch(colortex1, receiver_pixel(pixel, size), 0).xy);
        float alignment = max(0.0, dot(neighbor_normal, normal));
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(offset));
        float plane_weighting = axis_weight.x * axis_weight.y * support;
        plane_support += plane_weighting;
        float weight = plane_weighting * (0.25 + 0.75 * pow(alignment, 8.0));
        // The fourth channel in the wavelet buffers measures noise.
        // The lighting pass needs coverage of this surface instead.
        sum += vec4(texelFetch(colortex12, pixel, 0).rgb, 1.0) * weight;
    }
    // A neighbouring wall removes a tap, not a fraction of the light.
    // Use the probe estimate only for absent rays or incompatible normals.
    return plane_support > 0.0 ? sum / plane_support : vec4(0.0);
}
