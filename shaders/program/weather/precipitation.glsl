#include "/lib/light/field.glsl"
#include "/lib/core/procedural_seed.glsl"
#include "/lib/world/scene.glsl"
#include "/lib/light/daylight.glsl"
#include "/lib/sky/falling_weather.glsl"
#include "/lib/sky/weather_pixels.glsl"
#include "/program/weather/illumination.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
// Cover the lamp field plus one wind cell and one cell for snow flutter.
const ivec3 workGroups = ivec3(111, 111, 1);
#include "/program/weather/particles.glsl"

vec4 precipitation_noise(ivec2 column_position, uint drop_index) {
    uint key =
        uint(column_position.x) * 0x9e3779b9u ^ uint(column_position.y) * 0x52c155d9u ^ drop_index * 0x85ebca6bu;
    return vec4(random_fraction(key ^ 0x1b873593u), random_fraction(key ^ 0xc2b2ae35u),
                random_fraction(key ^ 0x299f31d0u), random_fraction(key ^ 0x24a19947u));
}

// Half-integer fall speeds all repeat in this vertical slab at the
// precipitation clock wrap. Lateral wind travels a whole number of cells.
const vec2 rain_wind = vec2(1.25, 0.5);
const float fall_period = 0.5 * precipitation_cycle_seconds;
#include "/program/weather/impacts.glsl"

// Positions here are relative to the eye. The launch site and grid column
// are only needed for impacts and never enter the display rasterizer.
struct FallingParticle {
    vec3 position;
    float speed;
    vec4 seed;
    bool snow;
    float spin;
};

void draw_precipitation(FallingParticle particle, float above_roof, float radius) {
    float distance_to_camera = length(particle.position);
    if (distance_to_camera < 0.42) return;
    vec4 clip = (gbufferProjection * gbufferModelView) * vec4(particle.position, 1.0);
    if (clip.w < 0.20 || any(greaterThan(abs(clip.xy), vec2(1.18 * clip.w)))) return;
    vec2 start_pixel = (clip.xy / clip.w * 0.5 + 0.5) * display_extent();
    // Far rain and snow are visible in pools of light. Reuse the same
    // trajectories and the same incident field as the fog, without tracing
    // a single additional shadow ray or extending the impact simulation.
    float nearby = 1.0 - smoothstep(0.66 * radius, radius, distance_to_camera);
    // Limit overlap in the cone of a far lamp without changing a drop's
    // seed as the eye moves. Fewer but longer trails preserve readability.
    float distance_fade = smoothstep(12.0, 37.0, distance_to_camera);
    float population = particle.snow ? float(crystals.length()) : float(gl_WorkGroupSize.x * gl_WorkGroupSize.y);
    float rank = (float(gl_LocalInvocationIndex) + 0.5) / population;
    float fraction = 1.0 - (particle.snow ? 0.42 : 0.72) * distance_fade;
    float density = 1.0 - smoothstep(fraction, fraction + 0.12, rank);
    if (density <= 0.0 && nearby <= 0.0) return;
    vec3 lamps = KV_LAMPS * interpolated_lamp_flux(particle.position);
    float lit = smoothstep(0.008, 0.18, peak(lamps)) * voxel_window_weight(camera_to_grid(particle.position));
    float visibility = mix(lit * density, 1.0, nearby);
    if (visibility <= 0.0) return;
    float fade = visibility * smoothstep(0.0, 80.0, precipitation_ceiling - particle.position.y)
                 * smoothstep(0.42, 1.28, distance_to_camera)
                 * (1.0 - smoothstep(12.0, 0.5 * fall_period, abs(particle.position.y)));
    float pixels_per_block = viewHeight / projected_view_height(clip.w);
    float depth = 0.5 + 0.5 * clip.z / clip.w;
    vec3 light = particle_light(particle.position, distance_to_camera, lamps,
                                particle.seed, particle.snow, particle.spin);
    if (particle.snow) {
        float crystal_size = mix(0.008, 0.021, particle.seed.w);
        float flake_radius = min(pixels_per_block * crystal_size, 0.012 * viewHeight);
        float opacity = KV_SNOW_OPACITY * rainStrength * fade * mix(0.68, 0.98, particle.seed.z);
        snow_crystal(start_pixel, max(flake_radius, 1.10 * lit), depth, light, opacity,
                     particle.seed, particle.spin);
        return;
    }

    // A short trail at distance keeps lit rain distinct from snow. Only
    // integrate the visible part above the roof, even at grazing angles.
    float shutter = mix(0.010, 0.020, lit * smoothstep(7.0, 29.0, clip.w));
    vec3 end = particle.position + vec3(rain_wind.x, -particle.speed, rain_wind.y)
               * min(shutter, above_roof / particle.speed);
    vec4 end_clip = (gbufferProjection * gbufferModelView) * vec4(end, 1.0);
    if (end_clip.w <= 0.12) return;
    vec2 end_pixel = (end_clip.xy / end_clip.w * 0.5 + 0.5) * display_extent();
    vec2 depths = vec2(depth, 0.5 + 0.5 * end_clip.z / end_clip.w);
    float width = pixels_per_block * (0.00062 + 0.00082 * particle.seed.w);
    float glint_width = lit * mix(0.075, 0.175, particle.seed.w);
    rain_streak(start_pixel, end_pixel, depths, light, width, glint_width,
                KV_RAIN_OPACITY * rainStrength * fade, particle.seed);
}

void launch_particle(ivec2 offset, int rain_radius) {
    // Preserve fractional travel late in a game and at large world x/z.
    float clock = precipitation_seconds;
    vec2 upwind_eye = eye_in_grid().xz - rain_wind * clock;
    ivec2 patch_origin = ivec2(floor(upwind_eye)) + offset;
    const ivec2 wind_stride = ivec2(rain_wind * precipitation_cycle_seconds);
    ivec2 site = (voxel_origin().xz + patch_origin - precipitation_cycle * wind_stride) & 65535;
    uint lane = gl_LocalInvocationIndex;
    vec4 seed = precipitation_noise(site, lane);
    vec2 launch = vec2(patch_origin) + seed.xy;
    vec2 horizontal_offset = launch + rain_wind * clock - eye_in_grid().xz;
    ivec2 cell = ivec2(floor(eye_in_grid().xz + horizontal_offset));
    WeatherColumn column = falling_weather(cell, rain_radius);
    if (column.kind == NO_PRECIPITATION) return;
    bool snow = column.kind == SNOW_COLUMN;
    if (snow && (lane >= uint(crystals.length()) || KV_SNOW_OPACITY == 0.0)) return;
    // Tie flutter to the falling seed rather than to the camera. Integer
    // turns per wind cycle keep both tilt and spin continuous at 64 s.
    float spin = 0.0;
    if (snow) {
        spin = 6.2831853 * (seed.x + clock * (10.0 + 2.0 * floor(seed.y * 13.0)) / precipitation_cycle_seconds);
        horizontal_offset += vec2(0.16 * cos(spin), 0.11 * sin(spin));
        cell = ivec2(floor(eye_in_grid().xz + horizontal_offset));
        column = falling_weather(cell, rain_radius);
        if (column.kind != SNOW_COLUMN) return;
    }
    float speed = (snow ? 1.0 + floor(seed.w * 3.0) : 19.0 + floor(seed.w * 11.0)) * 0.5;
    float initial_height = fall_period * seed.z - float(voxel_origin().y & (int(fall_period) - 1));
    float base = initial_height - fall_period
                 * floor((initial_height - speed * clock - eye_in_grid().y + 0.5 * fall_period) / fall_period);
    float height_offset = base - speed * clock - eye_in_grid().y;
    if (!snow && (KV_SPLASHES != 0.0 || KV_RIPPLES > 0.0)
        && all(lessThanEqual(abs(offset), ivec2(rain_radius + 2))))
        resolve_impact(cell, vec3(launch.x, base, launch.y), clock, speed, seed);
    if (!snow && KV_RAIN_OPACITY == 0.0) return;
    float above_roof = eye_in_grid().y + height_offset - float(column.roof_height);
    if (above_roof < 0.0 || height_offset >= precipitation_ceiling) return;
    vec3 position = vec3(horizontal_offset.x, height_offset, horizontal_offset.y);
    draw_precipitation(FallingParticle(position, speed, seed, snow, spin), above_roof, float(rain_radius));
}

// Keep the local rain/snow boundary fixed in world space as the camera
// moves. Only native columns are observations. Extrapolated particles
// and their wind offsets must never leave wet marks in the next biome.
void record_ground_weather(ivec2 offset, int radius) {
    if (any(greaterThanEqual(uvec2(offset + WEATHER_WIDTH / 2), uvec2(WEATHER_WIDTH)))) return;
    if (radius > 0 && max(abs(offset.x), abs(offset.y)) > radius) return;
    ivec2 column = ivec2(floor(eye_in_grid().xz)) + offset;
    // With no weather draw at all, release the old footprint to Iris's
    // climate value. A missing column inside a valid draw is dry.
    uint exposure = unobserved_column;
    if (radius > 0) exposure = precipitation_column(column).kind == RAIN_COLUMN ? rainy_column : dry_column;
    rain_exposure[rain_exposure_index(column)] = exposure;
}

void main() {
    if (rainStrength <= 0.0 || !camera_ready()) return;
    int rain_radius = int(precipitation_radius);
    ivec2 offset = ivec2(gl_WorkGroupID.xy) - ivec2(gl_NumWorkGroups.xy / 2u);
    if (KV_WET > 0.0 && gl_LocalInvocationIndex == 0u) record_ground_weather(offset, rain_radius);
    if (!show_precipitation && KV_RIPPLES == 0.0) return;
    if (rain_radius == 0 || precipitation_ceiling <= -0.5 * fall_period) return;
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
