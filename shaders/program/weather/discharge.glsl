// One invocation per frame, after the cloud windows have scrolled.
// The same forecast that places the rain deck locates the electrical
// channel. Resolve both ends once, then hold them in world space.
#include "/lib/sky/lightning.glsl"
#include "/program/weather/channel.glsl"

float charge_height(CloudColumn forecast) {
    return forecast.deck_base + min(60.0, 0.12 * forecast.deck_thickness) - cameraPosition.y;
}

const float discharge_seconds = 0.62;

void ground_discharge(vec3 impact, float seed, vec2 drift) {
    float azimuth = seed * 6.2831853;
    vec2 reach = vec2(cos(azimuth), sin(azimuth)) * mix(44.0, 134.0, fract(seed * 9.41));
    vec2 cloud = impact.xz + reach;
    float top = max(impact.y + 180.0, charge_height(forecast_at_offset(cloud, drift)));
    discharge_origin = vec4(cloud.x, top, cloud.y, 0.0);
    discharge_target = vec4(impact, 0.0);
    discharge_state.xy = vec2(seed, 1.0);
    // Two chords follow the bright lower channel in glossy reflections.
    // These are actual vertices of the trunk, evaluated once per event.
    Strand trunk = strand_between(discharge_target.xyz, discharge_origin.xyz, 0u);
    float lower = trunk_fraction(trunk_segments / 8u);
    float upper = trunk_fraction(3u * trunk_segments / 8u);
    lower_chord_offset = vec4(channel_point(trunk, lower, trunk_levels) - impact, 0.0);
    upper_chord_offset = vec4(channel_point(trunk, upper, trunk_levels) - impact, 0.0);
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
    CloudColumn left = forecast_at_offset(first, drift);
    CloudColumn right = forecast_at_offset(last, drift);
    // A storm can be building or thinning out. Only connect columns
    // that can sustain an overcast layer at both ends of the channel.
    float thickness = min(left.deck_thickness, right.deck_thickness);
    float water = deck_water(deck_fraction(), thickness) * cloud_density_scale();
    if (water < 0.07 || min(left.moisture, right.moisture) < 0.33) return;
    discharge_origin = vec4(first.x, charge_height(left), first.y, 0.0);
    discharge_target = vec4(last.x, charge_height(right), last.y, age);
    discharge_state.xy = vec2(seed, 0.0);
}

// A white return stroke and a weaker re-strike. Width is
// measured in seconds. A long frame still catches the first return.
float discharge_pulse(float age, float seed) {
    float first = exp2(-14.0 * age);
    float delay = 0.115 + 0.095 * fract(41.7 * seed);
    float second = max(0.0, age - delay);
    float echo = smoothstep(delay - 0.022, delay, age) * exp2(-17.0 * second);
    return (first + (0.33 + 0.55 * fract(seed * 5.7)) * echo) * (1.0 - smoothstep(0.40, discharge_seconds, age));
}

void update_discharge(bool reset, float dt, vec2 drift) {
    bool restart = reset || dt < 0.0 || dt > 1.0;
    // Keep millisecond precision after the game clock wraps. The longest
    // interval is twelve seconds, so a one-hour wrap is also a slot boundary.
    float clock = frameTimeCounter;
    float cycle = clock * (KV_CLOUD_FLASHES / 6.0);
    int interval = int(floor(cycle));
    float seed = hash12(vec2(interval, int(cloud_seed & 4095u)) + vec2(1.7, 3.13));
    float trigger = 0.15 + 0.64 * fract(seed * 27.31);
    float trigger_time = (float(interval) + trigger) * 6.0 / max(0.5, KV_CLOUD_FLASHES);
    bool crossed = !restart && previous_frame_seconds < trigger_time && clock >= trigger_time;
    if (restart) {
        discharge_target = vec4(0.0, 0.0, 0.0, 1.0);
        discharge_origin = vec4(0.0);
        discharge_state = vec3(0.0);
        previous_bolt_sample = vec4(0.0);
        lower_chord_offset = upper_chord_offset = vec4(0.0);
    } else if (discharge_target.w < 1.0 || previous_bolt_sample.w > 0.0) {
        vec3 movement = vec3(cameraPositionInt - previousCameraPositionInt)
                        + (cameraPositionFract - previousCameraPositionFract);
        discharge_origin.xyz -= movement;
        discharge_target.xyz -= movement;
        discharge_target.w += dt;
    }
    discharge_state.z = flash_intensity();

    // Iris holds an eye-relative sample between ticks. Compare positions
    // only on a fresh sample. Otherwise fast flight looks like a new hit.
    bool bolt = lightningBoltPosition.w > 0.0 && KV_LIGHTNING > 0.0;
    bool fresh_sample = any(notEqual(previous_bolt_sample, lightningBoltPosition));
    if (bolt && fresh_sample &&
        (previous_bolt_sample.w <= 0.0 || distance(lightningBoltPosition.xyz, discharge_target.xyz) > 0.1)) {
        vec2 site = vec2(cameraPositionInt.xz & 4095) + cameraPositionFract.xz + lightningBoltPosition.xz;
        ground_discharge(lightningBoltPosition.xyz, hash12(floor(site) + floor(clock)), drift);
    } else if (!bolt && crossed && render_clouds && KV_LIGHTNING > 0.0 && KV_CLOUD_FLASHES > 0.0
               && thunderStrength > 0.15 && cloud_coverage() > 0.0 && discharge_target.w > discharge_seconds) {
        cloud_discharge(seed, drift, min(clock - trigger_time, 0.028));
    }
    previous_bolt_sample = lightningBoltPosition;
    float pulse = discharge_target.w < discharge_seconds ? discharge_pulse(discharge_target.w, discharge_seed()) : 0.0;
    float strength = is_ground_strike() ? 1.0 : thunderStrength * saturate(cloud_coverage());
    discharge_origin.w = pulse * strength * KV_LIGHTNING;
}
