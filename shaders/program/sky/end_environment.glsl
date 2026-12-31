#include "/lib/sky/void.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(64, 20, 1);
layout(rgba16f) uniform writeonly image2D environmentImage;

void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    if (frameCounter > 1 && (output_pixel.y & 3) != (frameCounter & 3)) return;
    // One seam guard column on either side keeps bilinear longitude samples continuous.
    vec2 extent = imageSize(environmentImage);
    vec2 uv = (vec2(output_pixel) + vec2(-0.5, 0.5)) / (extent - vec2(2.0, 0.0));
    float azimuth = (uv.x - 0.5) * 6.2831853;
    float elevation = (uv.y - 0.5) * 3.14159265;
    vec3 direction = vec3(cos(azimuth) * cos(elevation), sin(elevation), sin(azimuth) * cos(elevation));
    imageStore(environmentImage, output_pixel, vec4(end_sky(direction, 0.015, false), 1.0));
}
