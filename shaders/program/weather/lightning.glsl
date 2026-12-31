#include "/program/weather/visibility.glsl"
#include "/lib/sky/weather_pixels.glsl"
#include "/lib/volume/fog.glsl"
#include "/program/weather/channel.glsl"
uniform sampler2D colortex9, colortex13;

// One workgroup per segment. A very near segment can cover several
// thousand pixels, so distribute the covered strip across all lanes.
layout(local_size_x = 32) in;
// Iris reads integer literals only. Trunk 1024, forks 12 x 64, tips 24 x 32.
const ivec3 workGroups = ivec3(2560, 1, 1);

float channel_visibility(vec2 uv, float distance_to_eye) {
    float transmission = sample_fog(uv, distance_to_eye).a;
    if (render_clouds) {
        float cloud_depth = textureLod(colortex13, uv, 0.0).r;
        if (cloud_depth > 0.0) {
            float opacity = textureLod(colortex9, uv, 0.0).a;
            float behind = smoothstep(0.81, 1.12, distance_to_eye / cloud_depth);
            transmission *= 1.0 - opacity * behind;
        }
    }
    return transmission * exp2(-distance_to_eye * (0.00033 + 0.00038 * rainStrength));
}

void arc_fragment(ivec2 pixel, float depth, float distance_to_eye, float intensity) {
    if (intensity < 0.00035 || any(greaterThanEqual(uvec2(pixel), uvec2(display_extent())))) return;
    ivec2 raster = weather_raster_pixel(vec2(pixel) + 0.5);
    intensity *= weather_transmission(raster, depth, distance_to_eye);
    if (intensity <= 0.0) return;
    atomicMax(weather_pixels[weather_index(pixel)], encode_arc(intensity));
}

// Clip at the eye before projection. Work follows the major axis, so a
// long diagonal costs as much as a vertical streak of the same length.
void raster_channel(vec3 first, vec3 last, float thickness, float power) {
    mat4 world_to_clip = gbufferProjection * gbufferModelView;
    vec4 start = world_to_clip * vec4(first, 1.0);
    vec4 end = world_to_clip * vec4(last, 1.0);
    if (max(start.w, end.w) < 0.12) return;
    if (start.w < 0.12) start = mix(start, end, (0.12 - start.w) / (end.w - start.w));
    if (end.w < 0.12) end = mix(end, start, (0.12 - end.w) / (start.w - end.w));
    vec3 start_ndc = 0.5 + 0.5 * start.xyz / start.w;
    vec3 end_ndc = 0.5 + 0.5 * end.xyz / end.w;
    vec2 p0 = start_ndc.xy * display_extent();
    vec2 p1 = end_ndc.xy * display_extent();
    vec2 direction = p1 - p0;
    float distance_to_eye = length(0.5 * (first + last));
    float screen_width = thickness * viewHeight / projected_view_height(0.5 * (start.w + end.w));
    float radius = clamp(screen_width, 0.45, viewHeight * 0.003);
    float spread = radius + 4.0 * max(0.85, viewHeight * 0.0018);
    if (any(lessThan(max(p0, p1), vec2(-spread))) || any(greaterThan(min(p0, p1), display_extent() + spread))) return;

    vec2 uv = clamp(0.5 * (start_ndc.xy + end_ndc.xy), 0.0, 1.0);
    float strength = power * channel_visibility(uv, distance_to_eye) * min(1.0, screen_width / radius);
    if (strength < 0.00035) return;
    bool horizontal = abs(direction.x) > abs(direction.y);
    if (horizontal) {
        p0 = p0.yx;
        p1 = p1.yx;
        direction = direction.yx;
    }
    float slope = abs(direction.y) > 0.0001 ? direction.x / direction.y : 0.0;
    float inv_length2 = 1.0 / max(dot(direction, direction), 0.0001);
    int low = max(0, int(floor(min(p0.y, p1.y) - spread)));
    int high = min(int(horizontal ? viewWidth : viewHeight), int(ceil(max(p0.y, p1.y) + spread)));
    int half_strip = int(ceil(1.415 * spread));
    int stride = half_strip * 2 + 1;
    int area = (high - low) * stride;
    for (int index = int(gl_LocalInvocationIndex); index < area; index += int(gl_WorkGroupSize.x)) {
        int row = low + index / stride;
        float row_coord = clamp(float(row) + 0.5, min(p0.y, p1.y), max(p0.y, p1.y));
        float center = p0.x + (row_coord - p0.y) * slope;
        int column = int(floor(center)) + (index % stride) - half_strip;
        vec2 relative = vec2(column, row) + 0.5 - p0;
        float along = saturate(dot(relative, direction) * inv_length2);
        float separation = length(relative - along * direction);
        if (separation > spread) continue;
        float core = saturate(radius + 0.5 - separation);
        float corona = max(0.0, separation - radius) / (spread - radius);
        float halo = 0.085 * exp2(-9.5 * corona * corona);
        float depth = mix(start_ndc.z, end_ndc.z, along);
        ivec2 pixel = horizontal ? ivec2(row, column) : ivec2(column, row);
        arc_fragment(pixel, depth, distance_to_eye, strength * (core + halo));
    }
}

void main() {
    if (!flash_active() || !camera_ready()) return;
    uint segment = gl_WorkGroupID.x;
    Strand strand = strand_between(discharge_target.xyz, discharge_origin.xyz, 0u);
    if (segment < trunk_segments) {
        float start = trunk_fraction(segment);
        float end = trunk_fraction(segment + 1u);
        vec3 first = channel_point(strand, start, trunk_levels);
        vec3 last = channel_point(strand, end, trunk_levels);
        raster_channel(first, last, 0.069, 14.0 * flash_intensity());
        return;
    }

    segment -= trunk_segments;
    bool twig = segment >= fork_count * fork_segments;
    if (twig) segment -= fork_count * fork_segments;
    uint count = twig ? twig_segments : fork_segments;
    uint branch = segment / count;
    strand = first_fork(strand, 1u + branch % fork_count);
    if (twig) strand = tributary(strand, branch + 1u + fork_count);

    float start = float(segment % count) / float(count);
    float end = start + 1.0 / float(count);
    float taper = (1.0 - start) * (0.44 + 0.56 * flash_intensity());
    float power = (twig ? 2.0 : 4.4) * taper;
    float width = (twig ? 0.017 : 0.033) * (0.29 + 0.71 * taper);
    int levels = twig ? twig_levels : fork_levels;
    vec3 first = channel_point(strand, start, levels);
    vec3 last = channel_point(strand, end, levels);
    raster_channel(first, last, width, power * flash_intensity());
}
