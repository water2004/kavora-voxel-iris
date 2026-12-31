// Rasterize after projection, at display resolution. Weather is sparse
// enough to visit just the covered pixels, including with an upscaler.
#include "/program/weather/visibility.glsl"

void write_particle(ivec2 pixel, float depth, uint payload, float opacity) {
    if (opacity < 0.5 / particle_opacity_levels || any(greaterThanEqual(uvec2(pixel), uvec2(display_extent())))) return;
    vec2 center = vec2(pixel) + 0.5;
    float transmission = weather_transmission(weather_raster_pixel(center), depth, 0.0);
    if (transmission == 0.0) return;
    opacity *= transmission;
    if ((payload & lens_mask) != 0u) {
        // A pane already transports the background. Never refract that
        // foreground a second time or pull a wall into the drop.
        ivec2 behind = weather_raster_pixel(center + lens_offset(payload));
        if (transmission < 1.0 || texelFetch(depthtex0, behind, 0).r <= depth) payload &= ~lens_mask;
    }
    atomicMax(weather_pixels[weather_index(pixel)], precipitation_sample(payload, opacity));
}

void soft_particle(vec2 center, float radius, float depth, uint color, float opacity) {
    int extent = int(ceil(radius));
    for (int y = -extent; y <= extent; y++) {
        for (int x = -extent; x <= extent; x++) {
            ivec2 pixel = ivec2(floor(center)) + ivec2(x, y);
            float coverage = saturate(radius + 0.5 - length(vec2(pixel) + 0.5 - center));
            write_particle(pixel, depth, color, opacity * coverage);
        }
    }
}

// At close range the two sides of the streak bend the background
// in opposite directions. The brighter shoulder reflects the upper sky.
// Only the resolved colour tap in final runs per covered lens pixel.
void rain_streak(vec2 start, vec2 end, vec2 depths, vec3 light, float width, float glint_width,
                 float opacity, vec4 seed) {
    // A bright subpixel streak can catch the eye without becoming a larger lens.
    float coverage = max(width, glint_width);
    vec2 motion = end - start;
    bool horizontal = abs(motion.x) > abs(motion.y);
    if (horizontal) {
        start = start.yx;
        end = end.yx;
    }
    if (end.y < start.y) {
        vec2 old_start = start;
        start = end;
        end = old_start;
        depths = depths.yx;
    }
    float span = end.y - start.y;
    if (span < 0.7) {
        soft_particle(horizontal ? start.yx : start, 0.7, depths.x, encode_precipitation_color(light), opacity * coverage);
        return;
    }
    float slope = (end.x - start.x) / span;
    vec2 across = normalize(vec2(1.0, -slope));
    if (horizontal) across = across.yx;
    float lens = smoothstep(0.085, 0.53, width);
    vec2 offset = across * (3.0 * lens);
    uint left_lens = rain_lens(offset);
    uint right_lens = rain_lens(-offset);
    float shoulder = mix(-0.32, 0.32, seed.x);
    uint left = encode_precipitation_color(light * (1.0 + shoulder)) | left_lens;
    uint right = encode_precipitation_color(light * (1.0 - shoulder)) | right_lens;
    uint glint = encode_precipitation_color(light * (1.32 + seed.y)) | left_lens;
    float intensity = opacity * min(0.72, coverage) * (1.0 + 0.21 * lens);
    int first = max(0, int(floor(start.y)));
    int last = min(int(horizontal ? viewWidth : viewHeight), int(ceil(end.y)));
    for (int row = first; row < last; ++row) {
        float along = saturate((float(row) + 0.5 - start.y) / span);
        float column = mix(start.x, end.x, along) - 0.5;
        float depth = mix(depths.x, depths.y, along);
        float fade = 4.0 * along * (1.0 - along);
        float weight = intensity * fade * (1.9 - 0.9 * fade);
        ivec2 pixel = ivec2(floor(column), row);
        bool catches_light = abs(along - (0.23 + 0.54 * seed.z)) < 0.095 * lens;
        write_particle(horizontal ? pixel.yx : pixel, depth, catches_light ? glint : left, weight * (1.0 - fract(column)));
        pixel.x++;
        write_particle(horizontal ? pixel.yx : pixel, depth, right, weight * fract(column));
    }
}

// Fold the projected crystal onto the nearest of six arms. The spine,
// side branches and centre are evaluated in pixels for smooth thin tips.
float crystal_coverage(vec2 point, float radius, float fork) {
    vec2 quadrant = abs(point);
    vec2 arm = quadrant;
    if (quadrant.y > 0.57735027 * quadrant.x) {
        arm = vec2(dot(quadrant, vec2(0.5, 0.8660254)), abs(dot(quadrant, vec2(-0.8660254, 0.5))));
    }
    float spine = length(vec2(max(arm.x - radius, 0.0), arm.y));
    vec2 branch = arm - vec2(radius * fork, 0.0);
    const vec2 axis = vec2(0.5, 0.8660254);
    float barb = length(branch - axis * clamp(dot(branch, axis), 0.0, radius * 0.34));
    float core = dot(arm, vec2(0.8660254, 0.5)) - radius * 0.23;
    float thickness = max(0.45, radius * 0.088);
    float edge = min(core, min(spine - thickness, barb - 0.78 * thickness));
    return saturate(0.5 - edge);
}

// The first 32 lanes each launch a flake. Small flakes finish in their
// own lane. Share larger footprints so a close flake never serializes
// the entire group behind one nested pixel loop.
struct Crystal {
    vec2 center;
    vec2 axis;
    float depth;
    float radius;
    float opacity;
    float tilt;
    float fork;
    uint color;
};
shared Crystal crystals[32];
shared uint crystal_mask;

void snow_crystal(vec2 center, float radius, float depth, vec3 light, float opacity, vec4 seed, float spin) {
    uint color = encode_precipitation_color(light);
    if (radius < 1.8) {
        soft_particle(center, max(0.52, radius * 0.77), depth, color, opacity);
        return;
    }
    float rotation = spin * 0.5 + seed.w * 6.2831853;
    vec2 axis = vec2(cos(rotation), sin(rotation));
    float tilt = 0.58 + 0.42 * abs(cos(spin));
    float fork = mix(0.43, 0.61, seed.y);
    uint lane = gl_LocalInvocationIndex;
    crystals[lane] = Crystal(center, axis, depth, radius, opacity, tilt, fork, color);
    atomicOr(crystal_mask, 1u << lane);
}

void draw_crystals() {
    const int lanes = int(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
    uint pending = crystal_mask;
    while (pending != 0u) {
        Crystal flake = crystals[findLSB(pending)];
        pending &= pending - 1u;
        float detail = smoothstep(1.8, 3.6, flake.radius);
        mat2 orientation = mat2(flake.axis, vec2(-flake.axis.y, flake.axis.x));
        float tilt = mix(1.0, flake.tilt, detail);
        int extent = int(ceil(flake.radius + 0.5));
        int span = 2 * extent + 1;
        for (int index = int(gl_LocalInvocationIndex); index < span * span; index += lanes) {
            ivec2 pixel = ivec2(floor(flake.center)) + ivec2(index % span, index / span) - extent;
            vec2 point = (vec2(pixel) + 0.5 - flake.center) * orientation;
            point.y /= tilt;
            float disk = saturate(0.77 * flake.radius + 0.5 - length(point));
            float coverage = mix(disk, crystal_coverage(point, flake.radius, flake.fork), detail);
            write_particle(pixel, flake.depth, flake.color, flake.opacity * coverage);
        }
    }
}
