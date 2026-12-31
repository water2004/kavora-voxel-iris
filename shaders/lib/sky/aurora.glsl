#ifndef KV_AURORA_GLSL
#define KV_AURORA_GLSL
#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
uniform int worldDay;

float aurora_hash(vec3 lattice_position) {
    uvec3 cell_bits = uvec3(ivec3(lattice_position));
    uint hash_bits = cell_bits.x * 1664525u + cell_bits.y * 1013904223u + cell_bits.z * 747796405u;
    hash_bits = (hash_bits ^ (hash_bits >> 16u)) * 2246822519u;
    hash_bits = (hash_bits ^ (hash_bits >> 13u)) * 3266489917u;
    hash_bits ^= hash_bits >> 16u;
    return float(hash_bits & 16777215u) * (1.0 / 16777215.0);
}

float aurora_noise(vec3 noise_position) {
    vec3 base_cell = floor(noise_position), cell_fraction = fract(noise_position);
    cell_fraction = cell_fraction * cell_fraction * (3.0 - 2.0 * cell_fraction);
    float lower_front = mix(aurora_hash(base_cell), aurora_hash(base_cell + vec3(1.0, 0.0, 0.0)), cell_fraction.x);
    float upper_front = mix(aurora_hash(base_cell + vec3(0.0, 1.0, 0.0)),
                            aurora_hash(base_cell + vec3(1.0, 1.0, 0.0)), cell_fraction.x);
    float lower_back = mix(aurora_hash(base_cell + vec3(0.0, 0.0, 1.0)),
                           aurora_hash(base_cell + vec3(1.0, 0.0, 1.0)), cell_fraction.x);
    float upper_back = mix(aurora_hash(base_cell + vec3(0.0, 1.0, 1.0)),
                           aurora_hash(base_cell + vec3(1.0, 1.0, 1.0)), cell_fraction.x);
    return mix(mix(lower_front, upper_front, cell_fraction.y), mix(lower_back, upper_back, cell_fraction.y),
               cell_fraction.z);
}

float signed_aurora_noise(vec3 noise_position) {
    return aurora_noise(noise_position) * 2.0 - 1.0;
}

float aurora_fractal_noise(vec3 noise_position) {
    float noise_sum = 0.0, amplitude = 1.0;
    const mat2 octave_rotation = mat2(0.814, 0.581, -0.581, 0.814);
    for (int octave = 0; octave < 3; octave++) {
        noise_sum += signed_aurora_noise(noise_position) * amplitude;
        noise_position = vec3(octave_rotation * noise_position.xy * 2.03 + vec2(3.7, 1.9), noise_position.z * 2.0);
        amplitude *= 0.62;
    }
    return noise_sum;
}

float aurora_ridge(vec2 curtain_position, float time, float rise, out float fine) {
    // Domain-warped zero-crossing ridge produces organic, meandering magnetic curtains.
    vec2 warp = vec2(signed_aurora_noise(vec3(curtain_position * 3.6 + vec2(time * 0.04, 0.0), 1.3)),
                     signed_aurora_noise(vec3(curtain_position * 3.6 + vec2(time * 0.03, 0.0), 6.7)));
    float distortion = aurora_fractal_noise(vec3(curtain_position + warp * 0.16, time * 0.055));

    // Knife-sharp lower boundary widening softly with altitude.
    float width = 0.048 + rise * 0.055;
    float ridge = exp(-pow(abs(distortion) / width, 1.4));

    // High-contrast vertical ray striations along the curtain.
    float ray_pattern = signed_aurora_noise(vec3(curtain_position * 24.0 + warp * 1.4, time * 0.045));
    fine = mix(0.20, 1.0, smoothstep(-0.30, 0.58, ray_pattern));

    // Large-scale patch modulation so curtains break into natural arcs instead of filling the dome.
    float arc = smoothstep(-0.35, 0.45, signed_aurora_noise(vec3(curtain_position * 0.68, 11.4 + time * 0.008)));
    return ridge * fine * arc;
}

vec3 aurora_radiance(vec3 view_direction, vec2 pixel_center) {
    if (KV_AURORA_MODE == 0 || KV_AURORA <= 0.0 || view_direction.y <= 0.015) return vec3(0.0);
    float sky_visibility = 1.0 - overhead_rain();
    float night = (1.0 - smoothstep(-0.20, -0.04, world_sun_direction().y)) * sky_visibility * sky_visibility;
    if (night <= 0.001) return vec3(0.0);

    float daily_seed = hash12(vec2(float(worldDay) + 0.37, float(KV_CLOUD_SEED) * 0.0013 + 7.1));
    float frost = viewer_climate().z;
    float presence = 1.0;
    if (KV_AURORA_MODE == 1) {
        // Cold biomes see the aurora more often on clear nights.
        float threshold = mix(0.58, 0.22, frost);
        presence = smoothstep(threshold, threshold + 0.18, daily_seed) * (0.7 + 0.5 * fract(daily_seed * 13.7));
    } else if (KV_AURORA_MODE == 2) {
        presence = frost * (0.75 + 0.35 * daily_seed);
    }
    if (presence <= 0.001) return vec3(0.0);

    float time = frameTimeCounter * max(0.25, KV_WIND) * 0.65;
    float tint = fract(daily_seed * 29.3) * 0.65;
    float angle = daily_seed * 6.2831853;
    mat2 daily_rotation = mat2(cos(angle), -sin(angle), sin(angle), cos(angle));
    vec2 curtain_offset = vec2(2.3, 4.1) + vec2(fract(daily_seed * 7.3), fract(daily_seed * 17.9)) * 6.0;

    // Temporal IGN jitter rotates cleanly under TAA to eliminate slice banding.
    vec2 jitter_position = pixel_center + float(frameCounter & 63) * vec2(5.588238, 11.176476);
    float jitter = fract(52.9829189 * fract(dot(jitter_position, vec2(0.06711056, 0.00583715))));

    // Spherical-shell ray intersection (R = 6371 km, aurora band 105..235 km).
    // Gives true horizon curvature and natural magnetic-zenith corona convergence overhead.
    const int LAYERS = 18;
    vec3 curtain = vec3(0.0);

    for (int sample_index = 0; sample_index < LAYERS; sample_index++) {
        float sample_fraction = (float(sample_index) + jitter) / float(LAYERS);
        float rise = mix(sample_fraction, sample_fraction * sample_fraction, 0.52);
        float step_weight = mix(1.0, 2.0 * sample_fraction, 0.52);

        float altitude_km = mix(105.0, 235.0, rise);
        float shell_distance_km = sqrt(planet_radius_km * planet_radius_km * view_direction.y * view_direction.y
                                       + 2.0 * planet_radius_km * altitude_km + altitude_km * altitude_km)
                                  - planet_radius_km * view_direction.y;
        float distance_fade = exp(-shell_distance_km * 0.0011);

        vec2 curtain_position = daily_rotation * (view_direction.xz * (shell_distance_km * 0.0052)) + curtain_offset;
        float fine;
        float ridge_intensity = aurora_ridge(curtain_position, time, rise, fine);
        if (ridge_intensity <= 0.0005) continue;

        // Bright rays reach higher than dim gaps; sharp bottom edge + soft upper tail.
        float decay = mix(4.2, 2.7, fine);
        float vertical_profile = smoothstep(0.0, 0.035, rise) * exp(-rise * decay);

        vec3 green = mix(vec3(0.025, 0.82, 0.42), vec3(0.12, 0.26, 0.62), smoothstep(0.06, 0.74, rise));
        vec3 blue = mix(vec3(0.05, 0.42, 1.0), vec3(0.68, 0.14, 0.74), smoothstep(0.04, 0.78, rise));
        vec3 curtain_color = mix(green, blue, tint);

        // Subtle nitrogen crimson/magenta rim exclusively along bright active lower edges.
        float lower_rim = exp(-rise * 26.0) * smoothstep(0.42, 0.92, ridge_intensity);
        curtain_color += vec3(0.78, 0.10, 0.42) * lower_rim * 0.55;

        curtain += curtain_color * (ridge_intensity * vertical_profile * step_weight * distance_fade);
    }

    // Soft linear HDR compression preserving vibrant color under AgX without clipping white.
    float horizon = smoothstep(0.015, 0.16, view_direction.y);
    vec3 hdr = (1.0 - exp(-curtain * 0.48)) * (0.36 * KV_AURORA * night * presence * horizon);
    return hdr;
}
#endif
