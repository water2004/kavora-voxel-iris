// One invocation per frame, after the cloud windows have scrolled.
// The same forecast that places the rain deck locates the electrical
// channel. Resolve both ends once, then hold them in world space.
#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_forecast.glsl"

#include "/lib/sky/lightning.glsl"
#include "/program/weather/channel.glsl"

// The cloud update samples the same moving column later in the frame.
vec4 storm_column(vec2 offset, vec2 drift) {
    ivec2 column = cameraPositionInt.xz + ivec2(floor(cameraPositionFract.xz + offset - drift));
    return columnClimate(column);
}

float charge_height(vec4 forecast) {
    return forecast.z + min(60.0, 0.12 * forecast.w) - cameraPosition.y;
}

void ground_discharge(vec3 impact, float seed, vec2 drift) {
    float azimuth = seed * 6.2831853;
    vec2 reach = vec2(cos(azimuth), sin(azimuth)) * mix(44.0, 134.0, fract(seed * 9.41));
    vec2 cloud = impact.xz + reach;
    float top = max(impact.y + 180.0, charge_height(storm_column(cloud, drift)));
    flashStart = vec4(cloud.x, top, cloud.y, 0.0);
    flashEnd = vec4(impact, 0.0);
    flashTiming.xy = vec2(seed, 1.0);
    // Two chords follow the bright lower channel in glossy reflections.
    // These are actual vertices of the trunk, evaluated once per event.
    Strand trunk = strand_between(flashEnd.xyz, flashStart.xyz, 0u);
    flashLower = vec4(channel_point(trunk, trunk_fraction(128u), trunk_levels) - impact, 0.0);
    flashUpper = vec4(channel_point(trunk, trunk_fraction(384u), trunk_levels) - impact, 0.0);
}

void cloud_discharge(float seed, vec2 drift, float age) {
    // Choose the bearing independently of the view. A changing yaw
    // must never drag a flash across the clouds.
    float azimuth = seed * 6.2831853;
    vec2 bearing = vec2(cos(azimuth), sin(azimuth));
    float distance_to_storm = mix(750.0, 2280.0, fract(seed * 83.12));
    vec2 center = bearing * distance_to_storm;
    vec2 arm = vec2(-bearing.y, bearing.x) * mix(310.0, 780.0, fract(seed * 19.71));
    vec2 first = center - arm;
    vec2 last = center + arm - bearing * 193.0;
    vec4 left = storm_column(first, drift);
    vec4 right = storm_column(last, drift);
    // A storm can be building or thinning out. Only connect columns
    // that can sustain an overcast layer at both ends of the channel.
    float water = layerWater(deckFraction(), min(left.w, right.w)) * cloudDensity();
    if (water < 0.07 || min(left.x, right.x) < 0.33) return;
    flashStart = vec4(first.x, charge_height(left), first.y, 0.0);
    flashEnd = vec4(last.x, charge_height(right), last.y, age);
    flashTiming.xy = vec2(seed, 0.0);
}

// A white return stroke and a weaker re-strike. Width is
// measured in seconds. A long frame still catches the first return.
float discharge_pulse(float age, float seed) {
    float first = exp2(-14.0 * age);
    float delay = 0.115 + 0.095 * fract(41.7 * seed);
    float second = max(0.0, age - delay);
    float echo = smoothstep(delay - 0.022, delay, age) * exp2(-17.0 * second);
    return (first + (0.33 + 0.55 * fract(seed * 5.7)) * echo) * (1.0 - smoothstep(0.40, 0.62, age));
}

void update_discharge(bool reset, float dt, vec2 drift) {
    bool restart = reset || dt < 0.0 || dt > 1.0;
    // Keep millisecond precision after the game clock wraps. The longest
    // interval is twelve seconds, so a one-hour wrap is also a slot boundary.
    float clock = frameTimeCounter;
    float cycle = clock * (KV_CLOUD_FLASHES / 6.0);
    int interval = int(floor(cycle));
    float seed = hash12(vec2(interval, int(cloudSeed & 4095u)) + vec2(1.7, 3.13));
    float trigger = 0.15 + 0.64 * fract(seed * 27.31);
    float trigger_time = (float(interval) + trigger) * 6.0 / max(0.5, KV_CLOUD_FLASHES);
    bool crossed = !restart && lastTimer < trigger_time && clock >= trigger_time;
    if (restart) {
        flashEnd = vec4(0.0, 0.0, 0.0, 1.0);
        flashStart = vec4(0.0);
        flashTiming = vec3(0.0);
        lastBoltSample = vec4(0.0);
        flashLower = flashUpper = vec4(0.0);
    } else if (flashEnd.w < 1.0 || lastBoltSample.w > 0.0) {
        vec3 movement = vec3(cameraPositionInt - previousCameraPositionInt)
                        + (cameraPositionFract - previousCameraPositionFract);
        flashStart.xyz -= movement;
        flashEnd.xyz -= movement;
        flashEnd.w += dt;
    }
    flashTiming.z = flashStart.w;

    // Iris holds an eye-relative sample between ticks. Compare positions
    // only on a fresh sample. Otherwise fast flight looks like a new hit.
    bool bolt = lightningBoltPosition.w > 0.0 && KV_LIGHTNING > 0.0;
    bool fresh_sample = any(notEqual(lastBoltSample, lightningBoltPosition));
    if (bolt && fresh_sample &&
        (lastBoltSample.w <= 0.0 || distance(lightningBoltPosition.xyz, flashEnd.xyz) > 0.1)) {
        vec2 site = vec2(cameraPositionInt.xz & 4095) + cameraPositionFract.xz + lightningBoltPosition.xz;
        ground_discharge(lightningBoltPosition.xyz, hash12(floor(site) + floor(clock)), drift);
    } else if (!bolt && crossed && render_clouds && KV_LIGHTNING > 0.0 && KV_CLOUD_FLASHES > 0.0
               && thunderStrength > 0.15 && cloudCover() > 0.0 && flashEnd.w > 0.62) {
        cloud_discharge(seed, drift, min(clock - trigger_time, 0.028));
    }
    lastBoltSample = lightningBoltPosition;
    float pulse = flashEnd.w < 0.62 ? discharge_pulse(flashEnd.w, flashTiming.x) : 0.0;
    float strength = flashTiming.y > 0.5 ? 1.0 : thunderStrength * saturate(cloudCover());
    flashStart.w = pulse * strength * KV_LIGHTNING;
}
