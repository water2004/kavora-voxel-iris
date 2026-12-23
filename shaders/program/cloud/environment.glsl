#include "/lib/cloud/cloud_ray.glsl"
#include "/lib/cloud/environment_ray.glsl"
#include "/lib/sky/galaxy.glsl"
layout(rgba16f) uniform writeonly image2D environmentImage;
// A relight refreshes the complete sky. The regular update interleaves
// rows like the environment pass in the standalone renderer.
void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    if (cloudRelight == 0 && (output_pixel.y & 3) != (frameCounter & 3)) return;
    vec3 view_direction = environmentRay(output_pixel, imageSize(environmentImage));
    float distance;
    vec4 layer = traceClouds(view_direction, CLOUD_SKY, vec2(0.5), true, distance);
    vec4 sky = vec4(layer.rgb + (1.0 - layer.a) * skyAir(view_direction, sunDir(), rainStrength), 1.0 - layer.a);
    float visibility = sky.a * stellarVisibility(view_direction);
    if (visibility > 0.0001) sky.rgb += visibility * milkyWay(galacticDirection(view_direction), 0.0123);
    imageStore(environmentImage, output_pixel, sky);
}
