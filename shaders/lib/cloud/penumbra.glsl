#include "/lib/cloud/state.glsl"
// The 192 samples of a complete line belong to one workgroup. Reading
// every texel before the first barrier makes the two scans safe in place.
// Integrate the projected square source with fractional boundary cells.
layout(rgba16f) uniform coherent image2D cloudShadowOut;
shared vec4 prefix[193];

vec4 integral(float sample_position) {
    int sample_index = min(191, int(sample_position));
    return mix(prefix[sample_index], prefix[sample_index + 1], sample_position - float(sample_index));
}

vec4 shadowAverage(float center, float radius) {
    float interval_start = max(0.0, center - radius), interval_end = min(192.0, center + radius);
    return (integral(interval_end) - integral(interval_start)) / (interval_end - interval_start);
}

void scan(int lane, int first, int offset, inout vec4 sum) {
    if (lane >= offset) sum += prefix[first + 3 - 3 * offset];
    barrier();
    prefix[first + 3] = sum;
    barrier();
}

void main() {
    float sine = keyDir().y;
    if (sine <= 0.04) return;
    int lane = int(gl_LocalInvocationIndex);
    int line = int(gl_WorkGroupID.x);
    int first = 3 * lane;
    ivec2 stepDir = ALONG_X ? ivec2(1, 0) : ivec2(0, 1);
    ivec2 first_pixel = first * stepDir + line * stepDir.yx;
    vec4 first_value = imageLoad(cloudShadowOut, first_pixel);
    vec4 pair_sum = first_value + imageLoad(cloudShadowOut, first_pixel + stepDir);
    vec4 sum = pair_sum + imageLoad(cloudShadowOut, first_pixel + 2 * stepDir);
    memoryBarrierImage();
    if (lane == 0) prefix[0] = vec4(0.0);
    prefix[first + 3] = sum;
    barrier();
    scan(lane, first, 1, sum);
    scan(lane, first, 2, sum);
    scan(lane, first, 4, sum);
    scan(lane, first, 8, sum);
    scan(lane, first, 16, sum);
    scan(lane, first, 32, sum);
    vec4 prior = prefix[first];
    prefix[first + 1] = prior + first_value;
    prefix[first + 2] = prior + pair_sum;
    barrier();

    // Radii on the plane perpendicular to the light. The first channel
    // spans from sea level to the lower deck, the others start inside it.
    float penumbra_scale = SUN_RADIUS / (sine * CLOUD_PITCH);
    float ground = (CLOUD_BASE - 64.0 + 128.0) * penumbra_scale;
    float aloft = max(0.5, 192.0 * penumbra_scale);
    for (int sample_index = 0; sample_index < 3; sample_index++) {
        float sample_center = float(first + sample_index) + 0.5;
        vec4 visibility = vec4(shadowAverage(sample_center, ground).r, shadowAverage(sample_center, aloft).gba);
        imageStore(cloudShadowOut, first_pixel + sample_index * stepDir, clamp(visibility, 0.0, 1.0));
    }
}
