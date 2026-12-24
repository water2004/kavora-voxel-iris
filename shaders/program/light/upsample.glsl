#include "/program/light/irradiance_grid.glsl"

// Apply the same plane test as reprojection. Keep fine shading normals
// separate from the geometric test so relief never splits a flat wall.
uniform sampler2D colortex20;

vec4 upsample_irradiance(vec2 screen_uv, vec3 position, vec3 face, vec3 normal) {
    ivec2 size = textureSize(colortex12, 0);
    vec2 texel = irradiance_texel(screen_uv, size);
    ivec2 base = ivec2(floor(texel));
    vec2 fraction = fract(texel);
    float span = render_pixel_span(length(position));
    vec3 sum = vec3(0.0);
    float total = 0.0;
    float error_sum = 0.0;
    float history_sum = 0.0;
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
        vec4 estimate = texelFetch(colortex12, pixel, 0);
        if (estimate.a < 0.0) continue;
        // Adjacent estimates share spatial taps. Interpolate their standard
        // errors without counting the four corners as independent samples.
        error_sum += weight * sqrt(estimate.a);
        history_sum += weight * receiver.w;
        sum += estimate.rgb * weight;
        total += weight;
    }
    float normalization = 1.0 / max(total, 1e-6);
    if (total <= 0.0) return vec4(0.0, 0.0, 0.0, -1.0);
    // A newly exposed surface has a current world estimate but no
    // independent temporal observations yet. Combine errors before
    // trusting the spatial estimate as much as a converged receiver.
    float observations = history_sum * normalization * float(KV_DIFFUSE_SAMPLES);
    vec3 mean = sum * normalization;
    float error = error_sum * normalization;
    return vec4(mean, length(vec2(error, length(mean) / observations)));
}
