// A broad art-directed band of converging shafts modulates the FFT
// caustics in suspension. Integrate along the projected ray footprint
// so thin shafts don't break up at the logarithmic shell boundaries.
float shaft_convergence(vec2 entry) {
    vec4 wave_noise = sample_noise_volume(vec3(entry, medium_seconds() * (164.0 / 65536.0)));
    float broad = smoothstep(0.52, 0.735, 0.57 * wave_noise.r + 0.43 * wave_noise.g);
    float narrow = smoothstep(0.53, 0.75, 0.41 * wave_noise.g + 0.59 * wave_noise.b);
    return 0.1 + 3.9 * broad * broad + 2.8 * narrow * narrow;
}

float underwater_shaft_gain(vec3 receiver_in_grid, vec3 to_light, vec3 to_surface,
                            float water_distance, vec2 footprint) {
    if (water_distance <= 0.0) return 1.0;
    vec2 entry_xz = water_entry_xz(receiver_in_grid, to_surface, water_distance);
    vec2 swell_slope = entry_swell_slope(entry_xz);
    vec2 slope = swell_slope * KV_SWELL;
    // Integer periods in the 65536 m and 65536 s rebasing windows.
    const float cycles = 2427.0 / 65536.0;
    vec2 entry = (entry_xz - 1.65 * slope) * cycles - vec2(388.0, 158.0) * (medium_seconds() / 65536.0);
    vec2 half_step = (0.288675 * cycles) * footprint;
    float shafts = 0.5 * (shaft_convergence(entry - half_step) + shaft_convergence(entry + half_step));

    // Horizontal caustic planes use vertical depth. Shaft coherence fades
    // with the full distance traveled along the refracted beam.
    float vertical_depth = water_distance * to_surface.y;
    float strength = caustic_strength(to_light.y, vertical_depth);
    float gain = 1.0;
    if (strength != 0.0)
        gain = min(2.6, caustic_gain(entry_xz, swell_slope, to_light, to_surface, vertical_depth, strength).x);
    float detail = 1.0 - smoothstep(0.17, 0.8, length(footprint));
    float coherence = smoothstep(0.2, 3.0, water_distance) * (1.0 - smoothstep(29.0, 49.0, water_distance));
    return mix(1.0, shafts * mix(1.0, gain, 0.82 * detail), coherence);
}

// Water occupies the first camera segment. The pixel shader supplies
// its exact endpoint, so it does not need a low-resolution depth approximation.
// Evaluate the directional source before integrating the three channels.
vec3 submerged_source(vec3 receiver_in_grid, vec3 ray, float slice_length) {
    uvec2 voxel = load_voxel(ivec3(floor(receiver_in_grid)));
    if (voxel_kind(voxel) == KV_SOLID) return vec3(0.0);
    vec3 to_light = key_light_direction();
    vec3 to_surface = refracted_sun_direction(to_light);
    float anisotropy = 0.4;
    WaterExit path;
    vec3 transmittance = trace_sun_through_water(receiver_in_grid, to_light, to_surface, path);
    float scatter_cosine = clamp(dot(ray, to_surface), -1.0, 1.0);
    float lobe = mix(henyey_greenstein(scatter_cosine, 0.47), henyey_greenstein(scatter_cosine, 0.78), 0.24);
    float gain = 1.0;
    if (!is_end && !is_nether) {
        vec2 footprint = slice_length * (ray.xz - ray.y * to_surface.xz / to_surface.y);
        gain = underwater_shaft_gain(receiver_in_grid, to_light, to_surface, path.distance, footprint);
    }
    vec3 sun = atmospheric_beam() * transmittance * lobe * gain * vec3(1.24, 1.65, 1.47);
    MediumLight field = medium_incident_light(receiver_in_grid, ray, anisotropy, true, slice_length);
    return KV_SHAFTS * sun + field.indirect + KV_LAMPS * field.lamps;
}
