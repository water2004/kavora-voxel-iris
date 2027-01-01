#include "/lib/core/scene_depth.glsl"
#include "/lib/sky/sky_air.glsl"

layout(local_size_x = 16, local_size_y = 16) in;
const ivec3 workGroups = ivec3(1, 1, 1);
layout(rgba16f) uniform writeonly image2D skyViewOut;
shared vec2 coverage[256];

// Iris shadows one light. At dusk the upper rim of the other disc can
// still light the air. Measure its exposed area once, after terrain and
// before fog. Keep the off-screen fraction separate for local sky access.
void main() {
    vec3 direction = -key_light_direction();
    if (!both_discs_visible(-direction.y)) return;
    float bottom = max(-SUN_RADIUS, horizon_cosine(eye_altitude_km()) - direction.y);
    vec3 right = normalize(vec3(direction.z, 0.0, -direction.x));
    vec2 sample_uv = (vec2(gl_LocalInvocationID.xy) + 0.5) / vec2(gl_WorkGroupSize.xy);
    vec3 sample_direction = direction + right * mix(-SUN_RADIUS, SUN_RADIUS, sample_uv.x);
    sample_direction.y += mix(bottom, SUN_RADIUS, sample_uv.y);
    vec4 clip = gbufferProjection * gbufferModelView * vec4(sample_direction, 0.0);
    vec2 uv = 0.5 + 0.5 * clip.xy / max(1e-6, clip.w) + current_jitter_uv();
    float weight = clip.w > 0.0 ? screen_edge_support(uv) : 0.0;
    float visible = weight > 0.0 && !opaque_hit(uv).found ? weight : 0.0;
    uint lane = gl_LocalInvocationIndex;
    coverage[lane] = vec2(visible, 1.0 - weight);
    barrier();
    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (lane < stride) coverage[lane] += coverage[lane + stride];
        barrier();
    }
    if (lane == 0u) imageStore(skyViewOut, ivec2(horizon_disc, 0), vec4(coverage[0] / 256.0, 0.0, 1.0));
}
