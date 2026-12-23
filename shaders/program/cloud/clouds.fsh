#include "/lib/cloud/screen.glsl"
#include "/lib/cloud/cloud_ray.glsl"
#include "/lib/volume/fog.glsl"

in vec2 uv;
uniform sampler2D colortex14;

// Quarter-resolution volumetric cloud raymarch outputs:
//   colortex14 (cloud_layer_out):  rgb = fog-attenuated cloud radiance, a = cloud opacity
//   colortex15 (cloud_depths_out): x = effective cloud distance, y = terrain stop distance
/* RENDERTARGETS: 14,15 */
layout(location = 0) out vec4 cloud_layer_out;
layout(location = 1) out vec2 cloud_depths_out;

void main() {
    vec2 sample_uv = uv + cloudOffset() / vec2(textureSize(colortex14, 0)) + currentJitter();
    float max_ray_dist = cloudEndpoint(sample_uv);
    vec3 ray_dir = worldRay(sample_uv);

    float spatial_noise = hash12(floor(gl_FragCoord.xy));
    float temporal_noise = fract(spatial_noise + 0.618033989 * float(frameCounter & 63));
    vec2 ray_jitter = temporal_sampling_enabled ? 0.07 + 0.86 * vec2(temporal_noise, spatial_noise) : vec2(0.5);

    float cloud_dist = 0.0;
#ifdef KV_CLOUDS
    cloud_layer_out = traceClouds(ray_dir, max_ray_dist, ray_jitter, false, cloud_dist);
    if (cloud_layer_out.a > 0.0) {
        vec4 fog_to_cloud = fogAt(sample_uv, cloud_dist);
        cloud_layer_out.rgb = fog_to_cloud.a * cloud_layer_out.rgb + fog_to_cloud.rgb * cloud_layer_out.a;
    }
#else
    cloud_layer_out = vec4(0.0);
#endif
    cloud_depths_out = vec2(cloud_dist, max_ray_dist);
}
