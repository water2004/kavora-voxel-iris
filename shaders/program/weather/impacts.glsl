// Reconstruct each impact in the voxel grid. Off-screen drops also feed
// the wave field, so neither the camera frustum nor drop opacity culls them.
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
            uint packed_slope = pack_ripple_vector(gradient, ripple_slope_scale);
            uint packed_velocity = pack_ripple_vector(velocity, ripple_velocity_scale);
            // Add signed gradients before reconstructing the normal, so
            // crossing waves can reinforce or cancel one another.
            int texel = ripple_index(ivec2(column, row));
            if (packed_slope != 0u) atomicAdd(slopes[texel], packed_slope);
            if (packed_velocity != 0u) atomicAdd(slopes[texel + RIPPLE_PLANE], packed_velocity);
        }
}

void splash(vec3 impact_position, float age, ivec3 ground, vec4 seed) {
    float radius = float(precipitation_radius);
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
    vec3 source = 1.85 * diffuse_sky_light() + 0.66 * atmospheric_beam()
                  + 1.12 * KV_LAMPS * mean_lamp_radiance(ground + ivec3(0, 1, 0));
    uint encoded_color = encode_precipitation_color(source);
    float alpha = fade * 0.39 * (1.0 - smoothstep(0.094, 0.234, age));
    float size = clamp(0.003 * viewHeight / clip.w, 0.51, 1.4);
    soft_particle((clip.xy / clip.w * 0.5 + 0.5) * display_extent(), size, 0.5 + 0.5 * clip.z / clip.w,
                  encoded_color, alpha);
}

// Follow the trajectory back across the two most recent column edges.
// Reject contacts in the lee of a raised bank. This test must be based
// on the event, not on how far the wind has advanced since it happened.
bool intercepted_upwind(vec3 impact_position, ivec2 column, int height, float speed) {
    vec2 edge = fract(impact_position.xz) / rain_wind;
    for (int crossing = 0; crossing < 2; crossing++) {
        int axis = edge.x < edge.y ? 0 : 1;
        float rise = speed * edge[axis];
        column[axis]--;
        int roof_height = precipitation_column(column).roof_height;
        if (roof_height > height && float(roof_height) > impact_position.y + rise) return true;
        edge[axis] += 1.0 / rain_wind[axis];
    }
    return false;
}

void resolve_impact(ivec2 cell, vec3 base, float clock, float speed, vec4 seed) {
    // During the .65 s shown after impact, both wind components move
    // less than one metre. Invert each candidate's height independently.
    for (int candidate = 0; candidate < 4; candidate++) {
        ivec2 column = cell - ivec2(candidate & 1, candidate >> 1);
        WeatherColumn hit = precipitation_column(column);
        float elapsed_time = clock - (base.y - float(hit.roof_height)) / speed;
        const float water_inset = 1.0 / 9.0;
        if (hit.kind != RAIN_COLUMN || elapsed_time < 0.0 || elapsed_time > ripple_lifetime + water_inset / speed)
            continue;
        ivec3 ground = ivec3(column.x, hit.roof_height - 1, column.y);
        uvec2 block = load_voxel(ground);
        uint kind = voxel_kind(block);
        bool water = kind == KV_WATER;
        if (!water && (kind != KV_SOLID || cell_light_fraction(block.x) > 0.0)) continue;
        float impact_time = (base.y - float(hit.roof_height) + (water ? water_inset : 0.0)) / speed;
        float age = clock - impact_time;
        if (age < 0.0 || age >= ripple_lifetime) continue;
        vec3 impact_position = base + impact_time * vec3(rain_wind.x, -speed, rain_wind.y);
        if (any(notEqual(ivec2(floor(impact_position.xz)), column))) continue;
        if (intercepted_upwind(impact_position, column, hit.roof_height, speed)) continue;
        splash(impact_position, age, ground, seed);
        return;
    }
}
