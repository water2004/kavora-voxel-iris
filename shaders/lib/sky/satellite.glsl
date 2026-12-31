// A slow orbit and axial precession. The gas giant is closer than
// the lensed sky. At conjunction it can occult part of the belt light.
const float ringed_planet_radius = 0.626;

// Interval coverage suppresses an unstable infinity of stripes towards the
// ring plane. The same extinction profile casts a soft shadow on the globe.
float ring_density(float ring_radius, float span) {
    float filter_width = clamp(span, 0.004, 0.35);
    float belt = smoothstep(1.13 - filter_width, 1.19 + filter_width, ring_radius)
                 * (1.0 - smoothstep(2.62 - filter_width, 2.78 + filter_width, ring_radius));
    float gap = smoothstep(1.67 - filter_width, 1.72 + filter_width, ring_radius)
                * (1.0 - smoothstep(1.8 - filter_width, 1.83 + filter_width, ring_radius));
    float broad_noise = lattice_value_noise(vec3(ring_radius * 6.0, 0.0, 77.0), 256, false);
    float medium_noise = lattice_value_noise(vec3(ring_radius * 33.0, 0.0, 51.0), 256, false) - 0.5;
    float fine_noise = lattice_value_noise(vec3(ring_radius * 145.0, 0.0, 19.0), 512, false) - 0.5;
    float depth = mix(broad_noise, 0.5, smoothstep(0.05, 0.22, filter_width));
    depth += 0.62 * medium_noise * (1.0 - smoothstep(0.009, 0.04, filter_width));
    depth += 0.42 * fine_noise * (1.0 - smoothstep(0.001, 0.012, filter_width));
    return 0.302 * belt * (1.0 - 0.94 * gap) * max(0.024, 0.06 + depth * depth * 0.69);
}

void planet_frame(out vec3 centre, out vec3 north) {
    float azimuth = (6.28318531 / 1024.0) * mod(frameTimeCounter, 1024.0);
    vec3 radial = vec3(sin(azimuth), 0.0, cos(azimuth));
    vec3 up = vec3(0.0, 1.0, 0.0);
    centre = normalize(radial + up * (-0.132 + 0.036 * sin(2.0 * azimuth)));
    north = normalize(up + 0.138 * cross(up, radial) + (0.103 - 0.24 * radial.z) * radial);
}

vec3 satellite(vec3 view_direction, vec3 light, float footprint, vec3 behind) {
    vec3 centre, north;
    planet_frame(centre, north);
    float forward = saturate(dot(centre, light));
    float center_projection = dot(view_direction, centre);
    float discriminant = ringed_planet_radius * ringed_planet_radius + center_projection * center_projection - 1.0;
    float planet_distance = 4.0;
    if (center_projection > 0.0 && discriminant > -0.044) {
        float hit_distance = center_projection - sqrt(max(0.0, discriminant));
        vec3 surface_normal = normalize(hit_distance * view_direction - centre);
        float limb = saturate(dot(-view_direction, surface_normal));
        float light_cosine = dot(surface_normal, light);
        float latitude_sine = dot(north, surface_normal);
        float weight = smoothstep(-footprint, footprint, discriminant);
        vec3 ring_position = (hit_distance * view_direction - centre) / ringed_planet_radius;
        float warp = sample_noise_volume(ring_position * 0.41).x - 0.5;
        float band = lattice_value_noise(vec3(latitude_sine * 25.0 + warp, 1.0, 7.0), 256, false);
        vec3 albedo = mix(vec3(0.55, 0.3, 0.24), vec3(0.97, 0.78, 0.61), band);
        float shadow = 1.0;
        float ring_dot_light = dot(north, light);
        if (ring_dot_light * latitude_sine < 0.0 && abs(ring_dot_light) > 0.0001) {
            float distance_to_ring = -latitude_sine / ring_dot_light;
            float optical_depth =
                ring_density(length(surface_normal + light * distance_to_ring), distance_to_ring * 0.054);
            shadow = exp(-optical_depth / abs(ring_dot_light));
        }
        vec3 ambient = vec3(0.00032, 0.00021, 0.00083) * (0.7 + band * band);
        float sun = 0.024 * shadow * max(0.0, light_cosine) / (0.27 + limb + abs(light_cosine));
        vec3 color = ambient + albedo * sun;
        color += vec3(0.017, 0.015, 0.019) * exp(-limb * 4.0) * smoothstep(-0.23, 0.65, light_cosine);
        behind = mix(behind, color, weight);
        float scale = max(0.0026, footprint);
        float halo = exp(-abs(discriminant) / scale) * (0.0026 / scale);
        // Grazing column of the upper atmosphere. Backlight is mostly
        // forward-scattered at conjunction, leaving a fine coloured rim.
        float hot = smoothstep(0.65, 0.98, forward);
        float phase = exp(-9.0 * max(0.0, 1.0 - dot(view_direction, light)));
        vec3 lighting = vec3(0.14, 0.093, 0.057) * phase + vec3(0.008, 0.006, 0.025) * hot;
        behind += vec3(0.019, 0.017, 0.043) * halo * (0.36 + 2.5 * saturate(light_cosine));
        behind += lighting * (halo + 0.18 * exp(-108.0 * abs(discriminant)));
        behind += 0.17 * exp(-140.0 * abs(discriminant)) * min(behind, vec3(0.44));
        if (discriminant > 0.0) planet_distance = hit_distance;
    }
    // Clip a thin, finite layer to the visible segment. Even when
    // crossing the ring plane there is a continuous visible fraction.
    const float ring_half_thickness = 0.0031;
    float latitude = dot(north, view_direction);
    float slope = max(0.00001, abs(latitude));
    float ring_plane_distance = dot(north, centre) * (latitude < 0.0 ? -1.0 : 1.0) / slope;
    float begin = max(0.0, ring_plane_distance - ring_half_thickness / slope);
    float end = min(planet_distance, ring_plane_distance + ring_half_thickness / slope);
    if (end <= begin) return behind;
    float hit_distance = 0.5 * (begin + end);
    vec3 ring_position = (hit_distance * view_direction - centre) / ringed_planet_radius;
    float ring_radius = length(ring_position);
    if (ring_radius < 1.02 || ring_radius > 3.14) return behind;
    float span = (hit_distance * footprint / slope + 0.087 * (end - begin)) / ringed_planet_radius;
    float fraction = min(1.0, (end - begin) * slope / (2.0 * ring_half_thickness));
    float depth = ring_density(ring_radius, span) * fraction;
    float optical_depth = depth / max(0.031, slope);
    float light_projection = min(0.0, dot(ring_position, light));
    float shadow = smoothstep(0.85, 1.15, length(ring_position - light_projection * light));
    // Integrate exp(-distance to the light - distance to the eye)
    // along the slant path through a homogeneous slab. Transmission
    // has a removable singularity at matching incident and exit angles.
    float ring_dot_light = dot(north, light);
    float incidence_cosine = max(0.02, abs(ring_dot_light)), view_cosine = max(0.031, slope);
    float view_transmittance = exp(-optical_depth), light_transmittance = exp(-depth / incidence_cosine);
    float ring_scattering =
        incidence_cosine / (incidence_cosine + view_cosine) * (1.0 - light_transmittance * view_transmittance);
    if (latitude * ring_dot_light > 0.0)
        ring_scattering =
            abs(incidence_cosine - view_cosine) < 0.002
                ? optical_depth * view_transmittance
                : (light_transmittance - view_transmittance) * incidence_cosine / (incidence_cosine - view_cosine);
    float angular_separation = 1.0 - clamp(dot(view_direction, light), -1.0, 1.0);
    float phase = 0.48 + 0.083 * pow(0.054 + angular_separation, -1.32);
    vec3 dust = vec3(0.163, 0.125, 0.098) * phase * (0.012 + 0.988 * shadow);
    return behind * view_transmittance + dust * (ring_scattering + 0.066 * (1.0 - view_transmittance))
           + vec3(0.018, 0.007, 0.014) * (1.0 - view_transmittance) * (1.0 - shadow);
}
