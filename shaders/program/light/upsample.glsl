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

// Biquadratic reconstruction on the actual receiving plane. A missing
// neighbour at a silhouette does not pull in light from behind the wall.
vec3 surface_irradiance(vec3 position, vec3 face) {
    vec3 point = cellSpace(position);
    ivec3 owner = ivec3(floor(point - 0.026 * face));
    int axis = normal_axis(face);
    int side = int(face[axis] < 0.0);
    uint tag = face_tag(owner, axis, side);
    ivec3 horizontal = face_offset((axis + 1) % 3, 0);
    ivec3 vertical = face_offset((axis + 2) % 3, 0);
    // Texel centres lie at 1/4 and 3/4 of each block. The stencil
    // crosses block edges exactly as it crosses an internal texel edge.
    vec3 local = clamp(point - vec3(owner), 0.0, 1.0);
    vec2 texel = 2.0 * vec2(dot(local, vec3(horizontal)), dot(local, vec3(vertical)));
    ivec2 nearest = min(ivec2(texel), ivec2(1));
    vec2 offset = texel - vec2(nearest) - 0.5;
    vec2 weights[3] = vec2[3](0.5 * (0.5 - offset) * (0.5 - offset),
                               0.75 - offset * offset,
                               0.5 * (0.5 + offset) * (0.5 + offset));
    vec3 sum = vec3(0.0);
    float weight_sum = 0.0;
    for (int row = 0; row < 3; ++row) {
        for (int column = 0; column < 3; ++column) {
            ivec2 tap = nearest + ivec2(column, row) - 1;
            ivec2 block_offset = tap >> 1;
            ivec3 neighbor = owner + horizontal * block_offset.x + vertical * block_offset.y;
            if (!inGrid(neighbor - gridBase())) continue;
            int address = face_address(neighbor, axis) + (tap.y & 1);
            uint entry = probeData[address][tap.x & 1];
            if ((entry >> 24u) != tag) continue;
            float weight = weights[column].x * weights[row].y;
            sum += energy(entry) * weight;
            weight_sum += weight;
        }
    }
    return sum / max(weight_sum, 1e-6);
}
