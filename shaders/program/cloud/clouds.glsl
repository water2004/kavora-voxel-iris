#include "/lib/cloud/screen.glsl"
#include "/lib/cloud/cloud_ray.glsl"
#include "/lib/volume/fog.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(0.33333334, 0.33333334);
layout(rgba16f) uniform writeonly image2D colorimg14;
layout(rg16f) uniform writeonly image2D colorimg15;

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 size = imageSize(colorimg14);
    if (!camera_ready() || any(greaterThanEqual(pixel, size))) return;
    vec2 uv = (vec2(pixel) + 0.5) / vec2(size);
    vec4 cloud_layer_out;
    vec2 sample_uv = uv + cloud_jitter_pixels() / vec2(size) + current_jitter_uv();
    float max_ray_dist = cloud_ray_limit(sample_uv);
    vec3 ray_dir = world_view_ray(sample_uv);

    float spatial_noise = hash12(vec2(pixel));
    float temporal_noise = fract(spatial_noise + 0.618033989 * float(frameCounter & 63));
    vec2 ray_jitter = temporal_sampling_enabled ? 0.07 + 0.86 * vec2(temporal_noise, spatial_noise) : vec2(0.5);

    float cloud_dist = 0.0;
#ifdef KV_CLOUDS
    cloud_layer_out = trace_clouds(ray_dir, max_ray_dist, ray_jitter, false, cloud_dist);
    // Only attenuate the cloud itself. Nearby in-scattering has unrelated
    // parallax and must never be carried by the cloud history.
    if (cloud_layer_out.a > 0.0) cloud_layer_out.rgb *= sample_fog(sample_uv, cloud_dist).a;
#else
    cloud_layer_out = vec4(0.0);
#endif
    imageStore(colorimg14, pixel, cloud_layer_out);
    imageStore(colorimg15, pixel, vec4(cloud_dist, max_ray_dist, 0.0, 0.0));
}
