#include "/lib/cloud/cloud_ray.glsl"
#include "/lib/cloud/environment_ray.glsl"
#include "/lib/sky/galaxy.glsl"
layout(rgba16f) uniform writeonly image2D environmentImage;
// A relight refreshes the complete sky. The regular update interleaves
// rows like the environment pass in the standalone renderer.
void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    if (refresh_cloud_material == 0) {
        // Keep adjacent invocations active while writing the same interleaved rows.
        output_pixel.y = output_pixel.y * 4 + (frameCounter & 3);
        if (output_pixel.y >= imageSize(environmentImage).y) return;
    }
    vec3 view_direction = cloud_environment_ray(output_pixel, imageSize(environmentImage));
    float distance;
    vec4 layer = trace_clouds(view_direction, CLOUD_SKY, vec2(0.5), true, distance);
    vec3 air = atmospheric_radiance(view_direction, world_sun_direction(), rainStrength);
    vec4 sky = vec4(layer.rgb + (1.0 - layer.a) * air, 1.0 - layer.a);
    float visibility = sky.a * stellar_visibility(view_direction);
    if (visibility > 0.0001) sky.rgb += visibility * milky_way(galactic_view_direction(view_direction), 0.0123);
    imageStore(environmentImage, output_pixel, sky);
}
