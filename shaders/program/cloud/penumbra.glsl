#include "/lib/cloud/state.glsl"
// The 192 samples of a complete line belong to one workgroup. Reading
// every texel before the first barrier makes the two scans safe in place.
// Integrate the projected square source with fractional boundary cells.
layout(rgba16f) uniform coherent image2D cloudShadowOut;
const int samples_per_line = 3 * int(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
shared vec4 prefix[samples_per_line + 1];

vec4 shadow_integral(float sample_position) {
    int sample_index = min(samples_per_line - 1, int(sample_position));
    return mix(prefix[sample_index], prefix[sample_index + 1], sample_position - float(sample_index));
}

vec4 mean_cloud_shadow(float center, float radius) {
    float interval_start = max(0.0, center - radius), interval_end = min(float(samples_per_line), center + radius);
    return (shadow_integral(interval_end) - shadow_integral(interval_start)) / (interval_end - interval_start);
}

void accumulate_prefix(int lane, int first, int offset, inout vec4 sum) {
    if (lane >= offset) sum += prefix[first + 3 - 3 * offset];
    barrier();
    prefix[first + 3] = sum;
    barrier();
}

void main() {
    if (KV_CLOUD_SHADOW == 0.0) return;
    float elevation_sine = key_light_direction().y;
    if (elevation_sine <= 0.04) return;
    int lane = int(gl_LocalInvocationIndex);
    int line = int(gl_WorkGroupID.x);
    int first = 3 * lane;
    ivec2 first_pixel = first * scan_axis + line * scan_axis.yx;
    vec4 first_value = imageLoad(cloudShadowOut, first_pixel);
    vec4 pair_sum = first_value + imageLoad(cloudShadowOut, first_pixel + scan_axis);
    vec4 sum = pair_sum + imageLoad(cloudShadowOut, first_pixel + 2 * scan_axis);
    memoryBarrierImage();
    if (lane == 0) prefix[0] = vec4(0.0);
    prefix[first + 3] = sum;
    barrier();
    accumulate_prefix(lane, first, 1, sum);
    accumulate_prefix(lane, first, 2, sum);
    accumulate_prefix(lane, first, 4, sum);
    accumulate_prefix(lane, first, 8, sum);
    accumulate_prefix(lane, first, 16, sum);
    accumulate_prefix(lane, first, 32, sum);
    vec4 prior = prefix[first];
    prefix[first + 1] = prior + first_value;
    prefix[first + 2] = prior + pair_sum;
    barrier();

    // Radii on the plane perpendicular to the light. The first channel
    // spans from sea level to the lower deck, the others start inside it.
    float penumbra_scale = SUN_RADIUS / (elevation_sine * cloud_shadow_pitch);
    float ground = (CLOUD_BASE - 64.0 + 128.0) * penumbra_scale;
    float aloft = max(0.5, 192.0 * penumbra_scale);
    for (int sample_index = 0; sample_index < 3; sample_index++) {
        float sample_center = float(first + sample_index) + 0.5;
        vec4 visibility = vec4(mean_cloud_shadow(sample_center, ground).r, mean_cloud_shadow(sample_center, aloft).gba);
        imageStore(cloudShadowOut, first_pixel + sample_index * scan_axis, clamp(visibility, 0.0, 1.0));
    }
}
