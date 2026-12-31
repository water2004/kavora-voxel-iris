#include "/lib/core/scene_depth.glsl"
#include "/lib/light/gloss_filter.glsl"

// Both axes use an apron of eight pixels on either side of a 64-pixel
// line. Reconstruct the surface and compress its radiance once per tap,
// even when sixteen nearby mirrors share it.
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex3;
#ifdef GLOSS_ROWS
layout(local_size_x = 64) in;
const ivec2 axis_step = ivec2(1, 0);
uniform sampler2D colortex22;
layout(rgba16f) uniform writeonly image2D colorimg18;
vec4 read_gloss(ivec2 pixel) {
    vec4 value = texelFetch(colortex22, pixel, 0);
    return vec4(root_radiance(value.rgb), value.a);
}
// Windows keep positive apparent distance in 18. All other pixels
// started with positive alpha in the regional lighting pass.
void write_gloss(ivec2 pixel, vec3 light, float width) {
    imageStore(colorimg18, pixel, vec4(light, width));
}
#else
layout(local_size_x = 1, local_size_y = 64) in;
const ivec2 axis_step = ivec2(0, 1);
uniform sampler2D colortex18, colortex2;
layout(rgba32f) uniform writeonly image2D colorimg22;
vec4 read_gloss(ivec2 pixel) { return texelFetch(colortex18, pixel, 0); }
// Only opaque samples have negative widths. Interface reflections are
// already weighted and must retain their path length for reprojection.
void write_gloss(ivec2 pixel, vec3 light, float width) {
    vec3 mirror = texelFetch(colortex2, pixel, 0).rgb;
    imageStore(colorimg22, pixel, vec4(light * luminance(light) * mirror * mirror, 0.0));
}
#endif

const int reach = 8;
const int line_length = int(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
const int span = line_length + 2 * reach;
shared vec4 rays[span];
shared vec3 positions[span];

void load_ray(ivec2 pixel, int index) {
    vec4 value = vec4(0.0);
    if (all(lessThan(uvec2(pixel), uvec2(render_extent())))) value = read_gloss(pixel);
    if (value.a < 0.0) {
        positions[index] = front_hit((vec2(pixel) + 0.5) * render_pixel_uv()).position;
    } else {
        positions[index] = vec3(0.0);
        value = vec4(0.0);
    }
    rays[index] = value;
}

vec4 weighted_ray(int index, vec3 normal, float plane) {
    vec4 light = rays[index];
    float gap = abs(dot(normal, positions[index]) - plane);
    float support = light.a < 0.0 ? 1.0 - smoothstep(0.016, 0.064, gap) : 0.0;
    return vec4(light.rgb, 1.0) * support;
}

void main() {
    if (KV_DEBUG != 0 || !camera_ready()) return;
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    int lane = int(gl_LocalInvocationIndex);
    int center = lane + reach;
    load_ray(pixel, center);
    if (lane < reach) load_ray(pixel - reach * axis_step, lane);
    if (lane >= line_length - reach) load_ray(pixel + reach * axis_step, center + reach);
    barrier();

    vec4 result = rays[center];
    if (result.a >= 0.0) return;
    vec3 ray = world_view_ray((vec2(pixel) + 0.5) * render_pixel_uv());
    vec3 normal = decode_octahedral(texelFetch(colortex3, pixel, 0).xy);
    float radius = min(float(reach), gloss_radius(ray, normal, -result.a, axis_step.y));
    vec3 mean = result.rgb;
    if (radius > 0.5) {
        float plane = dot(normal, positions[center]);
        vec4 sum = vec4(mean, 1.0) * gloss_weight(0.0, radius);
        int count = int(ceil(radius - 0.5));
        for (int offset = 1; offset <= count; ++offset) {
            vec4 pair = weighted_ray(center - offset, normal, plane) + weighted_ray(center + offset, normal, plane);
            sum += gloss_weight(float(offset), radius) * pair;
        }
        mean = sum.rgb / sum.w;
    }
    write_gloss(pixel, mean, result.a);
}
