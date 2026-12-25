#include "/lib/core/scene_depth.glsl"
#include "/program/light/irradiance_grid.glsl"

uniform sampler2D colortex20;
uniform sampler2D IRRADIANCE_INPUT;
layout(location = 0) out vec4 filtered_irradiance;

// Three triangular stencils at strides 1, 2 and 4 span all the
// directional strata. Weight only by geometry. A bright direction
// can be the only sample of a window in a dark room.
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 size = textureSize(colortex20, 0);
    vec4 receiver = texelFetch(colortex20, pixel, 0);
    filtered_irradiance = vec4(0.0);
    if (receiver.w <= 0.0) return;
    ivec2 full_pixel = receiver_pixel(pixel, size);
    vec3 position = opaque_hit((vec2(full_pixel) + 0.5) * pixelSize()).position;
    float pixel_span = render_pixel_span(length(position));
    vec3 face = octDecode(receiver.yz);

    // Carry unnormalised RGB and valid angular weight together. A sliver
    // behind a silhouette must not amplify a single ray into a hemisphere.
    vec4 sum = 4.0 * texelFetch(IRRADIANCE_INPUT, pixel, 0);
    for (int row = -1; row <= 1; ++row) {
        for (int column = -1; column <= 1; ++column) {
            if (column == 0 && row == 0) continue;
            ivec2 neighbor = pixel + stride * ivec2(column, row);
            if (any(greaterThanEqual(uvec2(neighbor), uvec2(size)))) continue;
            vec4 metadata = texelFetch(colortex20, neighbor, 0);
            float support = plane_weight(metadata, position, face, pixel_span);
            float weight = column != 0 && row != 0 ? 1.0 : 2.0;
            sum += texelFetch(IRRADIANCE_INPUT, neighbor, 0) * (support * weight);
        }
    }
    filtered_irradiance = sum * (1.0 / 16.0);
}
