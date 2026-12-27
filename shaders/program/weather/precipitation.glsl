#include "/lib/world/scene.glsl"
#include "/lib/light/daylight.glsl"
#include "/lib/sky/rain_field.glsl"
#include "/lib/sky/weather_pixels.glsl"
uniform sampler2D depthtex0;
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(37, 37, 1);

vec4 weatherNoise(ivec2 column_position, uint drop_index) {
    uint key =
        uint(column_position.x) * 0x9e3779b9u ^ uint(column_position.y) * 0x52c155d9u ^ drop_index * 0x85ebca6bu;
    uvec4 random_bits = key ^ uvec4(0x1b873593u, 0xc2b2ae35u, 0x299f31d0u, 0x24a19947u);
    random_bits = (random_bits ^ (random_bits >> 16u)) * 0x7feb352du;
    random_bits = (random_bits ^ (random_bits >> 15u)) * 0x846ca68bu;
    return vec4(random_bits ^ (random_bits >> 16u)) * exp2(-32.0);
}

void cover(ivec2 pixel, float projected_depth, uint encoded_color, float alpha) {
    if (alpha < 0.002 || any(greaterThanEqual(uvec2(pixel), uvec2(displaySize())))) return;
    ivec2 scene_pixel = ivec2((vec2(pixel) + 0.5) * sceneScale());
    if (texelFetch(depthtex0, scene_pixel, 0).r <= projected_depth * 0.5 + 0.5) return;
    atomicMax(weatherPixels[weather_index(pixel)], precipitation_sample(encoded_color, alpha));
}

void streak(vec2 start_pixel, vec2 end_pixel, float projected_depth, uint encoded_color, float opacity) {
    vec2 direction = end_pixel - start_pixel;
    bool swap_axes = abs(direction.x) > abs(direction.y);
    vec2 line_start = swap_axes ? start_pixel.yx : start_pixel;
    vec2 line_end = swap_axes ? end_pixel.yx : end_pixel;
    if (line_end.y < line_start.y) {
        vec2 previous_start = line_start;
        line_start = line_end;
        line_end = previous_start;
    }
    float slope = (line_end.x - line_start.x) / max(0.001, line_end.y - line_start.y);
    int first_row = int(floor(line_start.y)), last_row = min(first_row + 92, int(ceil(line_end.y)));
    for (int row = first_row; row < last_row; row++) {
        float column = line_start.x + slope * (float(row) + 0.5 - line_start.y) - 0.5;
        float edge_weight = saturate(min(line_end.y - float(row), float(row + 1) - line_start.y));
        ivec2 pixel = ivec2(floor(column), row);
        cover(swap_axes ? pixel.yx : pixel, projected_depth, encoded_color,
              opacity * edge_weight * (1.0 - fract(column)));
        pixel.x++;
        cover(swap_axes ? pixel.yx : pixel, projected_depth, encoded_color, opacity * edge_weight * fract(column));
    }
}

void flake(vec2 center, float radius_pixels, float projected_depth, uint encoded_color, float opacity) {
    int extent = int(ceil(radius_pixels));
    for (int offset_y = -extent; offset_y <= extent; offset_y++)
        for (int offset_x = -extent; offset_x <= extent; offset_x++) {
            ivec2 pixel = ivec2(floor(center)) + ivec2(offset_x, offset_y);
            float falloff = saturate(radius_pixels + 0.5 - length(vec2(pixel) + 0.5 - center));
            cover(pixel, projected_depth, encoded_color, opacity * falloff);
        }
}

// A 16 m square scrolls in whole metres. Rebuild from the current time
// rather than advecting an image. An impact keeps its original world point.

const vec2 RAIN_WIND = vec2(1.25, 0.5);

// One signed sum in each radix-65536 digit. Add signed x before casting
// to uint, and subtract the recovered low digit before unpacking y.
uint slopePair(vec2 slope, float scale) {
    ivec2 quantized_slope = ivec2(round(slope * scale));
    return (uint(quantized_slope.y) << 16u) + uint(quantized_slope.x);
}

void ripple(vec2 point, float age, float energy) {
    // Short dispersive wave packet. Phase and group velocities are
    // distinct. Differentiate the moving envelope for optical motion.
    float life_fraction = clamp(age / 0.65, 0.0, 1.0);
    float attack_fraction = clamp(age / 0.072, 0.0, 1.0);
    float attack = attack_fraction * attack_fraction * (3.0 - 2.0 * attack_fraction);
    float tail = (1.0 - life_fraction) * (1.0 - life_fraction);
    float amplitude = energy * attack * tail;
    float amplitude_rate = energy
                           * (6.0 * attack_fraction * (1.0 - attack_fraction) * tail / 0.072
                              - 2.0 * attack * (1.0 - life_fraction) / 0.65);
    float front = 0.027 + age * 0.23;
    vec2 center = (point - floor(eye_in_grid().xz)) * 32.0 + 256.0;
    ivec2 low = max(ivec2(0), ivec2(floor(center - 32.0 * (front + 0.095))));
    ivec2 high = min(ivec2(511), ivec2(ceil(center + 32.0 * (front + 0.095))));
    for (int row = low.y; row <= high.y; row++)
        for (int column = low.x; column <= high.x; column++) {
            vec2 delta = (vec2(column, row) + 0.5 - center) / 32.0;
            float radial_distance = length(delta);
            float distance_from_crest = radial_distance - front;
            if (abs(distance_from_crest) > 0.095) continue;
            float envelope = exp(-600.0 * distance_from_crest * distance_from_crest);
            float phase = radial_distance * 54.0 - age * 23.3;
            float wave_sine = sin(phase);
            vec2 radial = envelope * delta / max(0.018, radial_distance);
            vec2 slope = radial * (amplitude * wave_sine);
            vec2 velocity = radial
                            * ((amplitude_rate + 276.0 * distance_from_crest * amplitude) * wave_sine
                               - 23.3 * amplitude * cos(phase));
            atomicAdd(slopes[slopeIndex(ivec2(column, row))], slopePair(slope, 16384.0));
            atomicAdd(slopes[slopeIndex(ivec2(column, row + 512))], slopePair(velocity, 1024.0));
        }
}

vec3 dropLight(ivec3 cell, bool snow) {
    vec3 sky = skyIrradiance() + 0.23 * atmosphericBeam();
    vec3 lamps = mean_lamp_radiance(cell);
    return sky * (snow ? 1.4 : 2.7) + lamps * (snow ? 0.88 : 0.65);
}

void splash(vec3 impact_position, float age, ivec3 ground, vec4 seed) {
    float radius = float(columnRadius);
    float distance_to_camera = length(impact_position - eye_in_grid());
    float fade = (1.0 - smoothstep(0.67 * radius, radius, distance_to_camera)) * rainStrength;
    if (fade <= 0.001) return;
    if (KV_RIPPLES > 0.0 && seed.w > 0.25 && distance_to_camera < 8.0)
        ripple(impact_position.xz, age, fade * mix(0.04, 0.083, seed.w));
    if (KV_SPLASHES == 0.0 || age > 0.234 || distance_to_camera > 7.0) return;
    float splash_height = age * (1.15 - 4.905 * age);
    vec2 side = vec2(cos(6.283 * seed.z), sin(6.283 * seed.z)) * 0.52 * age;
    vec3 particle_position = impact_position - eye_in_grid() + vec3(side.x, splash_height + 0.012, side.y);
    vec4 clip = (gbufferProjection * gbufferModelView) * vec4(particle_position, 1.0);
    if (clip.w < 0.3 || any(greaterThan(abs(clip.xy), vec2(1.06 * clip.w)))) return;
    vec3 source = 1.58 * dropLight(ground + ivec3(0, 1, 0), false);
    uint encoded_color = encode_precipitation_color(source);
    float alpha = fade * 0.39 * (1.0 - smoothstep(0.094, 0.234, age));
    float size = clamp(0.003 * viewHeight / clip.w, 0.51, 1.4);
    flake((clip.xy / clip.w * 0.5 + 0.5) * displaySize(), size, clip.z / clip.w, encoded_color, alpha);
}

// Follow the trajectory back across the two most recent column edges.
// Reject contacts in the lee of a raised bank. This test must be based
// on the event, not on how far the wind has advanced since it happened.
bool intercepted(vec3 impact_position, ivec2 column, int height, float speed) {
    vec2 edge = fract(impact_position.xz) / RAIN_WIND;
    for (int crossing = 0; crossing < 2; crossing++) {
        int axis = edge.x < edge.y ? 0 : 1;
        float rise = speed * edge[axis];
        column[axis]--;
        int roof_height = precipitationAt(column).roof_height;
        if (roof_height > height && float(roof_height) > impact_position.y + rise) return true;
        edge[axis] += 1.0 / RAIN_WIND[axis];
    }
    return false;
}

void impact(ivec2 cell, vec3 base, float clock, float speed, vec4 seed, uint lane) {
    if (lane >= 36u) return;
    // During the .65 s shown after impact, both wind components move
    // less than one metre. Invert each candidate's height independently.
    for (int candidate = 0; candidate < 4; candidate++) {
        ivec2 column = cell - ivec2(candidate & 1, candidate >> 1);
        WeatherColumn hit = precipitationAt(column);
        float elapsed_time = clock - (base.y - float(hit.roof_height)) / speed;
        if (hit.kind != RAIN_COLUMN || elapsed_time < 0.0 || elapsed_time > 0.67) continue;
        ivec3 ground = ivec3(column.x, hit.roof_height - 1, column.y);
        uvec2 block = load_voxel(ground);
        bool water = voxel_kind(block) == KV_WATER;
        if (!water && (voxel_kind(block) != KV_SOLID || cell_light_fraction(block.x) > 0.0)) continue;
        float impact_time = (base.y - float(hit.roof_height) + (water ? 1.0 / 9.0 : 0.0)) / speed;
        float age = clock - impact_time;
        if (age < 0.0 || age >= 0.65) continue;
        vec3 impact_position = base + impact_time * vec3(RAIN_WIND.x, -speed, RAIN_WIND.y);
        if (any(notEqual(ivec2(floor(impact_position.xz)), column))) continue;
        if (!intercepted(impact_position, column, hit.roof_height, speed))
            splash(impact_position, age, ground, seed);
    }
}

void main() {
    if (rainStrength <= 0.0 || !camera_ready()) return;
    int rain_radius = int(columnRadius);
    if (rain_radius == 0 || any(greaterThanEqual(gl_WorkGroupID.xy, uvec2(2 * rain_radius + 5)))) return;
    const vec2 wind = RAIN_WIND;
    // All speeds are half-integers and wrap after 64 s in a 32 m slab.
    // Preserve fractional travel late in a game and at large world x/z.
    int cycle = int(floor(frameTimeCounter / 64.0));
    float clock = mod(frameTimeCounter, 64.0);
    vec2 frame = eye_in_grid().xz - wind * clock;
    ivec2 offset = ivec2(gl_WorkGroupID.xy) - rain_radius - 2;
    ivec2 patch_origin = ivec2(floor(frame)) + offset;
    ivec2 site = (voxel_origin().xz + patch_origin - cycle * ivec2(80, 32)) & 65535;
    uint lane = gl_LocalInvocationIndex;
    vec4 seed = weatherNoise(site, lane);
    vec2 launch = vec2(patch_origin) + seed.xy;
    vec2 horizontal_offset = launch + wind * clock - eye_in_grid().xz;
    ivec2 cell = ivec2(floor(eye_in_grid().xz + horizontal_offset));
    WeatherColumn column = precipitationAt(cell);
    if (column.kind == NO_PRECIPITATION) return;
    bool snow = column.kind == SNOW_COLUMN;
    if (snow && lane >= 32u) return;
    float speed = (snow ? 1.0 + floor(seed.w * 3.0) : 19.0 + floor(seed.w * 11.0)) * 0.5;
    float first = 32.0 * seed.z - float(voxel_origin().y & 31);
    float base = first - 32.0 * floor((first - speed * clock - eye_in_grid().y + 16.0) / 32.0);
    float height_offset = base - speed * clock - eye_in_grid().y;
    float top = float(column.roof_height);
    vec3 start = vec3(horizontal_offset.x, height_offset, horizontal_offset.y);
    if (!snow && (KV_SPLASHES != 0.0 || KV_RIPPLES > 0.0))
        impact(cell, vec3(launch.x, base, launch.y), clock, speed, seed, lane);
    if (eye_in_grid().y + height_offset < top) return;
    float distance_to_camera = length(start);
    float radius = float(columnRadius);
    if (distance_to_camera >= radius || distance_to_camera < 0.42) return;
    vec4 clip = (gbufferProjection * gbufferModelView) * vec4(start, 1.0);
    if (clip.w < 0.20 || any(greaterThan(abs(clip.xy), vec2(1.18 * clip.w)))) return;
    vec2 start_pixel = (clip.xy / clip.w * 0.5 + 0.5) * displaySize();
    vec3 end = start + vec3(wind.x, -speed, wind.y) * min(0.012, (eye_in_grid().y + height_offset - top) / speed);
    vec4 end_clip = (gbufferProjection * gbufferModelView) * vec4(end, 1.0);
    if (end_clip.w <= 0.12) return;
    vec2 end_pixel = (end_clip.xy / end_clip.w * 0.5 + 0.5) * displaySize();
    float fade =
        smoothstep(0.42, 1.5, distance_to_camera) * (1.0 - smoothstep(0.66 * radius, radius, distance_to_camera));
    float pixel = 0.5 * viewHeight / (clip.w * length(gbufferProjectionInverse[1].xyz));
    ivec3 light_cell = ivec3(floor(eye_in_grid() + start));
    vec3 source = dropLight(light_cell, snow);
    uint encoded_color = encode_precipitation_color(source);
    float weight = rainStrength * fade * (snow ? KV_SNOW_OPACITY : KV_RAIN_OPACITY);
    if (snow)
        flake(start_pixel, clamp(pixel * 0.012, 0.55, 4.0), clip.z / clip.w, encoded_color, 0.7 * weight);
    else
        streak(start_pixel, end_pixel, clip.z / clip.w, encoded_color,
               weight * min(0.54, pixel * (0.00056 + 0.00065 * seed.w)));
}
