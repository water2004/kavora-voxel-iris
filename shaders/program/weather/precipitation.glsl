#include "/lib/world/scene.glsl"
#include "/lib/light/daylight.glsl"
#include "/lib/sky/falling_weather.glsl"
#include "/lib/sky/weather_pixels.glsl"
#include "/program/weather/illumination.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
// Cover the lamp field plus one wind cell and one cell for snow flutter.
const ivec3 workGroups = ivec3(111, 111, 1);
#include "/program/weather/particles.glsl"

vec4 weatherNoise(ivec2 column_position, uint drop_index) {
    uint key =
        uint(column_position.x) * 0x9e3779b9u ^ uint(column_position.y) * 0x52c155d9u ^ drop_index * 0x85ebca6bu;
    uvec4 random_bits = key ^ uvec4(0x1b873593u, 0xc2b2ae35u, 0x299f31d0u, 0x24a19947u);
    random_bits = (random_bits ^ (random_bits >> 16u)) * 0x7feb352du;
    random_bits = (random_bits ^ (random_bits >> 15u)) * 0x846ca68bu;
    return vec4(random_bits ^ (random_bits >> 16u)) * exp2(-32.0);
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

const float ripple_lifetime = 0.65;

// Each incoming drop can land once. Share its crest with the workgroup
// so a single old, wide ring doesn't keep the entire group waiting.
struct RainRipple {
    vec2 center;
    float front;
    float width;
    float speed;
    float amplitude;
    float amplitude_rate;
};
shared RainRipple ripples[gl_WorkGroupSize.x * gl_WorkGroupSize.y];
shared uint ripple_count;

// Use the two sides of one travelling crest for the reflected and
// refracted images. Both the slope and its derivative vanish at the rim.
// The time derivative drives the same optical motion as the wind waves.
void queue_ripple(vec2 point, float age, float strength, float drop_size) {
    const float rise = 0.065;
    float attack = smoothstep(0.0, rise, age);
    float decay = 1.0 - smoothstep(rise, ripple_lifetime, age);
    float attack_time = min(age / rise, 1.0);
    float decay_time = max((age - rise) / (ripple_lifetime - rise), 0.0);
    float energy = strength * mix(0.036, 0.090, drop_size);
    float amplitude = energy * attack * decay;
    float amplitude_rate = energy * 6.0 * (attack_time * (1.0 - attack_time) / rise
                                          - decay_time * (1.0 - decay_time) / (ripple_lifetime - rise));
    float speed = mix(0.32, 0.44, drop_size);
    float width = mix(0.040, 0.053, drop_size);
    float front = 0.5 * width + age * speed;
    vec2 center = rain_texel_center(point, eye_in_grid().xz);
    float extent = (front + width) * RIPPLE_TEXELS_PER_BLOCK;
    if (any(lessThan(center + extent, vec2(0.0))) || any(greaterThan(center - extent, vec2(RIPPLE_SIDE)))) return;
    uint index = atomicAdd(ripple_count, 1u);
    ripples[index] = RainRipple(center, front, width, speed, amplitude, amplitude_rate);
}

void draw_ripple(RainRipple ring) {
    float extent = (ring.front + ring.width) * RIPPLE_TEXELS_PER_BLOCK;
    ivec2 low = max(ivec2(0), ivec2(ceil(ring.center - extent - 0.5)));
    ivec2 high = min(ivec2(RIPPLE_SIDE - 1), ivec2(floor(ring.center + extent - 0.5)));
    ivec2 first = low + ivec2(gl_LocalInvocationID.xy);
    ivec2 stride = ivec2(gl_WorkGroupSize.xy);
    for (int row = first.y; row <= high.y; row += stride.y)
        for (int column = first.x; column <= high.x; column += stride.x) {
            vec2 delta = (vec2(column, row) + 0.5 - ring.center) / RIPPLE_TEXELS_PER_BLOCK;
            float radius = length(delta);
            float offset = (radius - ring.front) / ring.width;
            float window = 1.0 - offset * offset;
            if (window <= 0.0) continue;

            // Height follows (1 - offset²)^4. Its radial derivative rises
            // inside the crest and falls outside. Peak slope is at ±1/√7.
            vec2 radial = delta / max(1.0 / RIPPLE_TEXELS_PER_BLOCK, radius);
            float slope_scale = -4.2013 * window * window;
            float slope = slope_scale * window * offset;
            float slope_rate = slope_scale * (1.0 - 7.0 * offset * offset) * (-ring.speed / ring.width);
            vec2 gradient = radial * (ring.amplitude * slope);
            vec2 velocity = radial * (ring.amplitude_rate * slope + ring.amplitude * slope_rate);
            uint packed_slope = slopePair(gradient, 16384.0);
            uint packed_velocity = slopePair(velocity, 1024.0);
            // Add signed gradients before reconstructing the normal, so
            // crossing waves can reinforce or cancel one another.
            int texel = slopeIndex(ivec2(column, row));
            if (packed_slope != 0u) atomicAdd(slopes[texel], packed_slope);
            if (packed_velocity != 0u) atomicAdd(slopes[texel + RIPPLE_PLANE], packed_velocity);
        }
}

void splash(vec3 impact_position, float age, ivec3 ground, vec4 seed) {
    float radius = float(columnRadius);
    float distance_to_camera = length(impact_position - eye_in_grid());
    float fade = (1.0 - smoothstep(0.67 * radius, radius, distance_to_camera)) * rainStrength;
    if (fade <= 0.001) return;
    if (KV_RIPPLES > 0.0) queue_ripple(impact_position.xz, age, fade, seed.w);
    if (KV_SPLASHES == 0.0 || age > 0.234 || distance_to_camera > 7.0) return;
    float splash_height = age * (1.15 - 4.905 * age);
    vec2 side = vec2(cos(6.283 * seed.z), sin(6.283 * seed.z)) * 0.52 * age;
    vec3 particle_position = impact_position - eye_in_grid() + vec3(side.x, splash_height + 0.012, side.y);
    vec4 clip = (gbufferProjection * gbufferModelView) * vec4(particle_position, 1.0);
    if (clip.w < 0.3 || any(greaterThan(abs(clip.xy), vec2(1.06 * clip.w)))) return;
    vec3 source = 1.85 * skyIrradiance() + 0.66 * atmosphericBeam()
                  + 1.12 * KV_LAMPS * mean_lamp_radiance(ground + ivec3(0, 1, 0));
    uint encoded_color = encode_precipitation_color(source);
    float alpha = fade * 0.39 * (1.0 - smoothstep(0.094, 0.234, age));
    float size = clamp(0.003 * viewHeight / clip.w, 0.51, 1.4);
    soft_particle((clip.xy / clip.w * 0.5 + 0.5) * displaySize(), size, 0.5 + 0.5 * clip.z / clip.w,
                  encoded_color, alpha);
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

void impact(ivec2 cell, vec3 base, float clock, float speed, vec4 seed) {
    // During the .65 s shown after impact, both wind components move
    // less than one metre. Invert each candidate's height independently.
    for (int candidate = 0; candidate < 4; candidate++) {
        ivec2 column = cell - ivec2(candidate & 1, candidate >> 1);
        WeatherColumn hit = precipitationAt(column);
        float elapsed_time = clock - (base.y - float(hit.roof_height)) / speed;
        const float water_inset = 1.0 / 9.0;
        if (hit.kind != RAIN_COLUMN || elapsed_time < 0.0 || elapsed_time > ripple_lifetime + water_inset / speed)
            continue;
        ivec3 ground = ivec3(column.x, hit.roof_height - 1, column.y);
        uvec2 block = load_voxel(ground);
        bool water = voxel_kind(block) == KV_WATER;
        if (!water && (voxel_kind(block) != KV_SOLID || cell_light_fraction(block.x) > 0.0)) continue;
        float impact_time = (base.y - float(hit.roof_height) + (water ? water_inset : 0.0)) / speed;
        float age = clock - impact_time;
        if (age < 0.0 || age >= ripple_lifetime) continue;
        vec3 impact_position = base + impact_time * vec3(RAIN_WIND.x, -speed, RAIN_WIND.y);
        if (any(notEqual(ivec2(floor(impact_position.xz)), column))) continue;
        if (intercepted(impact_position, column, hit.roof_height, speed)) continue;
        splash(impact_position, age, ground, seed);
        return;
    }
}

void launch_particle(ivec2 offset, int rain_radius) {
    const vec2 wind = RAIN_WIND;
    // All speeds are half-integers and wrap after 64 s in a 32 m slab.
    // Preserve fractional travel late in a game and at large world x/z.
    float clock = precipitationTime;
    vec2 frame = eye_in_grid().xz - wind * clock;
    ivec2 patch_origin = ivec2(floor(frame)) + offset;
    ivec2 site = (voxel_origin().xz + patch_origin - precipitationCycle * ivec2(80, 32)) & 65535;
    uint lane = gl_LocalInvocationIndex;
    vec4 seed = weatherNoise(site, lane);
    vec2 launch = vec2(patch_origin) + seed.xy;
    vec2 horizontal_offset = launch + wind * clock - eye_in_grid().xz;
    ivec2 cell = ivec2(floor(eye_in_grid().xz + horizontal_offset));
    WeatherColumn column = falling_weather(cell, rain_radius);
    if (column.kind == NO_PRECIPITATION) return;
    bool snow = column.kind == SNOW_COLUMN;
    if (snow && (lane >= uint(crystals.length()) || KV_SNOW_OPACITY == 0.0)) return;
    // Tie flutter to the falling seed rather than to the camera. Integer
    // turns per wind cycle keep both tilt and spin continuous at 64 s.
    float spin = 0.0;
    if (snow) {
        spin = 6.2831853 * (seed.x + clock * (10.0 + 2.0 * floor(seed.y * 13.0)) / 64.0);
        horizontal_offset += vec2(0.16 * cos(spin), 0.11 * sin(spin));
        cell = ivec2(floor(eye_in_grid().xz + horizontal_offset));
        column = falling_weather(cell, rain_radius);
        if (column.kind != SNOW_COLUMN) return;
    }
    float speed = (snow ? 1.0 + floor(seed.w * 3.0) : 19.0 + floor(seed.w * 11.0)) * 0.5;
    float first = 32.0 * seed.z - float(voxel_origin().y & 31);
    float base = first - 32.0 * floor((first - speed * clock - eye_in_grid().y + 16.0) / 32.0);
    float height_offset = base - speed * clock - eye_in_grid().y;
    vec3 start = vec3(horizontal_offset.x, height_offset, horizontal_offset.y);
    if (!snow && (KV_SPLASHES != 0.0 || KV_RIPPLES > 0.0)
        && all(lessThanEqual(abs(offset), ivec2(rain_radius + 2))))
        impact(cell, vec3(launch.x, base, launch.y), clock, speed, seed);
    if (!snow && KV_RAIN_OPACITY == 0.0) return;
    float above_roof = eye_in_grid().y + height_offset - float(column.roof_height);
    if (above_roof < 0.0 || height_offset >= precipitationCeiling) return;
    float distance_to_camera = length(start);
    float radius = float(rain_radius);
    if (distance_to_camera < 0.42) return;
    vec4 clip = (gbufferProjection * gbufferModelView) * vec4(start, 1.0);
    if (clip.w < 0.20 || any(greaterThan(abs(clip.xy), vec2(1.18 * clip.w)))) return;
    vec2 start_pixel = (clip.xy / clip.w * 0.5 + 0.5) * displaySize();
    // Far rain and snow are visible in pools of light. Reuse the same
    // trajectories and the same incident field as the fog, without tracing
    // a single additional shadow ray or extending the impact simulation.
    float nearby = 1.0 - smoothstep(0.66 * radius, radius, distance_to_camera);
    // Limit overlap in the cone of a far lamp without changing a drop's
    // seed as the eye moves. Fewer but longer trails preserve readability.
    float distance_fade = smoothstep(12.0, 37.0, distance_to_camera);
    float population = snow ? float(crystals.length()) : float(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
    float rank = (float(lane) + 0.5) / population;
    float fraction = 1.0 - (snow ? 0.42 : 0.72) * distance_fade;
    float density = 1.0 - smoothstep(fraction, fraction + 0.12, rank);
    if (density <= 0.0 && nearby <= 0.0) return;
    vec3 lamps = KV_LAMPS * interpolated_lamp_flux(start);
    float lit = smoothstep(0.008, 0.18, peak(lamps)) * voxel_window_weight(camera_to_grid(start));
    float visibility = mix(lit * density, 1.0, nearby);
    if (visibility <= 0.0) return;
    float fade = visibility * smoothstep(0.0, 80.0, precipitationCeiling - height_offset)
                 * smoothstep(0.42, 1.28, distance_to_camera)
                 * (1.0 - smoothstep(12.0, 16.0, abs(height_offset)));
    float pixels_per_block = viewHeight / projected_view_height(clip.w);
    float depth = 0.5 + 0.5 * clip.z / clip.w;
    vec3 light = particle_light(start, distance_to_camera, lamps, seed, snow, spin);
    if (snow) {
        float crystal_size = mix(0.008, 0.021, seed.w);
        float flake_radius = min(pixels_per_block * crystal_size, 0.012 * viewHeight);
        float opacity = KV_SNOW_OPACITY * rainStrength * fade * mix(0.68, 0.98, seed.z);
        snow_crystal(start_pixel, max(flake_radius, 1.10 * lit), depth, light, opacity, seed, spin);
        return;
    }

    // A short trail at distance keeps lit rain distinct from snow. Only
    // integrate the visible part above the roof, even at grazing angles.
    float shutter = mix(0.010, 0.020, lit * smoothstep(7.0, 29.0, clip.w));
    vec3 end = start + vec3(wind.x, -speed, wind.y) * min(shutter, above_roof / speed);
    vec4 end_clip = (gbufferProjection * gbufferModelView) * vec4(end, 1.0);
    if (end_clip.w <= 0.12) return;
    vec2 end_pixel = (end_clip.xy / end_clip.w * 0.5 + 0.5) * displaySize();
    vec2 depths = vec2(depth, 0.5 + 0.5 * end_clip.z / end_clip.w);
    float width = pixels_per_block * (0.00062 + 0.00082 * seed.w);
    float glint_width = lit * mix(0.075, 0.175, seed.w);
    rain_streak(start_pixel, end_pixel, depths, light, width, glint_width,
                KV_RAIN_OPACITY * rainStrength * fade, seed);
}

void main() {
    if (rainStrength <= 0.0 || !camera_ready()) return;
    int rain_radius = int(columnRadius);
    if (rain_radius == 0 || precipitationCeiling <= -16.0) return;
    ivec2 offset = ivec2(gl_WorkGroupID.xy) - ivec2(gl_NumWorkGroups.xy / 2u);
    if (length(vec2(offset)) > float(gl_NumWorkGroups.x / 2u)) return;
    if (gl_LocalInvocationIndex == 0u) {
        crystal_mask = 0u;
        ripple_count = 0u;
    }
    barrier();
    launch_particle(offset, rain_radius);
    barrier();
    for (uint index = 0u; index < ripple_count; ++index)
        draw_ripple(ripples[index]);
    draw_crystals();
}
