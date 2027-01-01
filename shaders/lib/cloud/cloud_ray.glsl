#include "/lib/sky/aerial_perspective.glsl"
#include "/lib/sky/lightning.glsl"
#include "/lib/cloud/liquid.glsl"
#include "/lib/cloud/cirrus.glsl"

// Clip both the detailed and distant marches to the same altitude interval.
// Horizontal rays inside the layer keep their original distance limits.
bool clip_to_cloud_layer(float camera_height, float vertical_speed, inout float entry_distance,
                         inout float exit_distance) {
    float cloud_top = CLOUD_BASE + CLOUD_EXTENT;
    if (vertical_speed == 0.0) {
        return camera_height >= CLOUD_BASE && camera_height <= cloud_top && entry_distance < exit_distance;
    }
    float base_crossing = (CLOUD_BASE - camera_height) / vertical_speed;
    float top_crossing = (cloud_top - camera_height) / vertical_speed;
    entry_distance = max(entry_distance, min(base_crossing, top_crossing));
    exit_distance = min(exit_distance, max(base_crossing, top_crossing));
    return entry_distance < exit_distance;
}

// Empty-space skipping must land on the same jittered samples as a full march.
// The integration and the skip calculation therefore share one step law.
struct CloudSteps {
    float minimum_step;
    float slope;
    bool can_skip_steps;
    float max_phase;
    vec2 phase_ratios;
    float log_step_growth;
    float inverse_log_growth;
};

CloudSteps cloud_steps(float camera_height, float vertical_direction, vec2 jitter, bool reflection) {
    float minimum_step = cloud_quality == 2 ? 1.75 : cloud_quality == 1 ? 3.85 : 4.60;
    float step_scale = (cloud_quality == 2 ? 0.00435 : cloud_quality == 1 ? 0.0095 : 0.0108) / view_magnification();
    // From high altitude a projected step can span a complete thin
    // voxel and its interpolation footprint. Bound the vertical fall
    // per interval by two of the shortest Y cells. Keep the same ray
    // sequence whether the background is open sky or a mountain.
    float fall = min(CLOUD_RANGE * max(0.0, -vertical_direction), max(0.0, camera_height - CLOUD_BASE));
    step_scale = min(step_scale, (24.0 - minimum_step * abs(vertical_direction)) / max(1.0, fall));
    float slope = reflection ? 0.017 : step_scale;
    // At smaller slopes the sqrt law can dominate. There we can still
    // avoid sampling empty space, but retain the exact reference steps.
    bool can_skip_steps = reflection || (slope >= 0.00128);
    // Nubis Cubed notes pp. 172, 174. Jitter only the sample.
    // Use the larger phase to bound all skipped samples in the blend.
    float max_phase = max(jitter.x, jitter.y);
    vec2 phase_ratios = slope / (1.0 + slope * vec2(max_phase, jitter.y));
    // log2(1+b), expanded before adding 1 to avoid losing significant
    // bits of the small slope over hundreds of consecutive steps.
    float log_step_growth = 1.44269504089 * slope * (1.0 - slope * (0.5 - slope * (1.0 / 3.0 - 0.25 * slope)));
    float inverse_log_growth = 1.0 / max(log_step_growth, 0.00001);
    return CloudSteps(reflection ? 4.0 : minimum_step, slope, can_skip_steps, max_phase, phase_ratios,
                      log_step_growth, inverse_log_growth);
}

float empty_interval_advance(CloudSteps steps, float ray_distance, float step_length, float width, float phase,
                             float empty_distance) {
    // Preserve the original jittered sequence in empty space.
    // With ds=a+b*t the displacement of sample n relative to
    // sample 0 is ds*(1+b*phase)*((1+b)^n-1)/b. Leave the last
    // five centimetres uncertified to cover rounding over long rays.
    if (empty_distance > 2.0 * width && steps.can_skip_steps) {
        // At a phase change the last discarded sample can be
        // later by up to (bound-phase) widths at the origin,
        // in addition to the geometric growth already counted.
        float safe_distance = empty_distance - 0.05;
        if (ray_distance < 250.0) safe_distance -= (steps.max_phase - phase) * width;
        float ratio = ray_distance < 250.0 ? steps.phase_ratios.x : steps.phase_ratios.y;
        float skipped_steps = ceil(log2(1.0 + safe_distance * ratio / width) * steps.inverse_log_growth);
        float skip_distance = (exp2(skipped_steps * steps.log_step_growth) - 1.0) * (width / steps.slope);
        return max(step_length, skip_distance);
    }
    return step_length;
}

// Return premultiplied radiance and opacity. Reprojection uses the opacity-weighted
// distance to the cloud along the ray, or zero when the ray missed the layer.
vec4 trace_detailed_clouds(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection,
                           CloudLighting light, out float mean_distance) {
    mean_distance = 0.0;
    float camera_height = cameraPosition.y;
    if (max_distance <= 0.0) return vec4(0.0);
    vec3 axis_sign = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(ray_direction, vec3(0.0)));
    // A clamped reciprocal is safe for conservative empty steps, but can
    // fabricate an intersection or truncate one in a horizontal slab.
    vec3 inverse_speed = 1.0 / max(abs(ray_direction), vec3(0.000001));
    float ray_distance = 0.0, exit_distance = max_distance;
    if (!clip_to_cloud_layer(camera_height, ray_direction.y, ray_distance, exit_distance)) return vec4(0.0);
    float horizontal_speed = length(ray_direction.xz);
    float inverse_horizontal_speed = 1.0 / max(0.000001, horizontal_speed);
    vec3 energy = vec3(0.0);
    float transmittance = 1.0, distance_moment = 0.0;
    CloudSteps steps = cloud_steps(camera_height, ray_direction.y, jitter, reflection);
    float transmittance_cutoff = light.forward_peak > 0.87 ? 0.00045 : 0.004;
    for (int step_index = 0; step_index < 4096 && ray_distance < exit_distance; step_index++) {
        // Increase the interval when a step falls below the projected
        // sample footprint. Limit the last one at a foreground occluder.
        float width = steps.minimum_step + steps.slope * ray_distance;
        if (!reflection) width = max(max(1.0, 0.08 * sqrt(ray_distance)), width);
        float step_length = min(exit_distance - ray_distance, width);
        float phase = mix(jitter.x, jitter.y, smoothstep(200.0, 250.0, ray_distance));
        float sample_distance = ray_distance + step_length * phase;
        vec3 sample_position =
            vec3(ray_direction.x * sample_distance, camera_height + ray_direction.y * sample_distance,
                 ray_direction.z * sample_distance);
        float radius = sample_distance * horizontal_speed;
        int cascade = cloud_cascade(radius);
        float height_cell = cloud_height_cell(sample_position.y);
        // Query the actual stratified sample. Positive clearance certifies
        // both a zero contribution here and an unoccupied interval ahead.
        float empty_distance = cloud_clear_distance(cascade, sample_position.xz, height_cell, inverse_speed, axis_sign);
        if (cascade < cloud_level_count - 1 && empty_distance > 0.0) {
            // Start testing the next torus slightly before the exact
            // join to cover float roundoff at kilometre distances.
            float join = CLOUD_JOIN[cascade] - 0.004;
            if (radius >= join)
                empty_distance = min(empty_distance, cloud_clear_distance(cascade + 1, sample_position.xz, height_cell,
                                                               inverse_speed, axis_sign));
            else
                empty_distance = min(empty_distance, (join - radius) * inverse_horizontal_speed);
            empty_distance = min(empty_distance, (CLOUD_END[cascade] - radius) * inverse_horizontal_speed);
        }
        if (empty_distance > 0.0) {
            ray_distance += empty_interval_advance(steps, ray_distance, step_length, width, phase, empty_distance);
            continue;
        }
        ray_distance += step_length;
        CloudPoint point = CloudPoint(sample_position, sample_distance, radius, cascade, height_cell);
        vec4 material = sample_cloud_material(point.level, point.position.xz, point.height_cell, point.radius);
        if (material.r < 0.001) continue;
        // The reflection atlas resolves the bulk density only. Keep erosion
        // noise and short sun rays exclusive to the camera march.
        float bulk = bulk_water_density(material);
        LiquidDensity density = reflection ? LiquidDensity(bulk, bulk)
                                           : erode_cloud(material, point.position, point.distance_to_eye);
        if (density.visible < 0.0005) continue;
        float absorbed = transmittance * (1.0 - exp(-cloud_extinction() * step_length * density.visible));
        vec3 source = cloud_source_radiance(light, point, material, density.intrinsic, reflection);
        if (!reflection && flash_active()) {
            vec3 offset = sample_position - vec3(0.0, camera_height, 0.0);
            float scattering = cloud_discharge_light(offset);
            source += arc_color * (scattering * (0.46 + 0.54 * material.a));
        }
        energy += absorbed * source;
        distance_moment += absorbed * sample_distance;
        transmittance -= absorbed;
        if (transmittance < transmittance_cutoff) break;
    }
    float alpha = 1.0 - transmittance;
    if (alpha < 0.0001) return vec4(0.0);
    mean_distance = distance_moment / alpha;
    return vec4(apply_aerial_perspective(energy / alpha, ray_direction, mean_distance) * alpha, alpha);
}

uniform sampler3D outerTex;

// Keep marching the original ray beyond the detailed rings. The two
// representations overlap between 21 and 24 km. Only a true sky ray
// can travel past the sentinel used by the half-float depth guides.
// Beyond the last detailed grid, integrate the lower-resolution field.
vec4 trace_liquid_clouds(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection, out float mean_distance) {
    float horizontal_speed = length(ray_direction.xz);
    float inverse_horizontal_speed = 1.0 / max(0.00001, horizontal_speed);
    float camera_height = cameraPosition.y;
    float near_limit = min(max_distance, CLOUD_END.w * inverse_horizontal_speed);
    CloudLighting light = cloud_lighting(ray_direction);
    vec4 near_layer = trace_detailed_clouds(ray_direction, near_limit, jitter, reflection, light, mean_distance);
    if (near_layer.a > 0.992) return near_layer;
    float ray_distance = CLOUD_JOIN.w * inverse_horizontal_speed;
    float exit_distance =
        min(109000.0 * inverse_horizontal_speed, max_distance == CLOUD_SKY ? 115000.0 : max_distance);
    if (!clip_to_cloud_layer(camera_height, ray_direction.y, ray_distance, exit_distance)) return near_layer;
    vec2 shift = cloud_grid_offsets[outer_level].xy;
    vec2 origin = vec2(wrapped_outer_column(outer_center()));
    float pitch = cloud_grid_offsets[outer_level].w * 0.5;
    float transmittance = 1.0, distance_moment = 0.0, irradiance = 0.0;
    float phase = jitter.y;
    for (int step_index = 0; step_index < 180 && ray_distance < exit_distance; step_index++) {
        float step_length = min(exit_distance - ray_distance,
                                min(335.0 + 0.012 * ray_distance, 148.0 / max(0.001, abs(ray_direction.y))));
        float sample_distance = ray_distance + step_length * phase;
        float sample_height = camera_height + sample_distance * ray_direction.y;
        float height_cell = cloud_height_cell(sample_height);
        vec2 grid = origin + (shift + ray_direction.xz * sample_distance) * pitch;
        float layer = clamp(height_cell / outer_height_stride, 0.5, float(outer_layers) - 0.5);
        vec3 outer_uv = vec3(grid, layer) / outer_atlas_size;
        vec2 outer_sample = sample_periodic_xz(outerTex, outer_uv).rg;
        float outer_opacity =
            smoothstep(CLOUD_JOIN.w, CLOUD_END.w, sample_distance * horizontal_speed) * outer_sample.r;
        float height = outer_height_stride * (12.0 + 0.1875 * height_cell);
        float absorb = transmittance * (1.0 - pow(1.0 - min(0.9999, outer_opacity), step_length / height));
        distance_moment += absorb * sample_distance;
        irradiance += absorb * outer_sample.g / max(0.0001, outer_sample.r);
        transmittance -= absorb;
        ray_distance += step_length;
        if (transmittance < 0.015) break;
    }
    float opacity = 1.0 - transmittance;
    if (opacity < 0.0001) return near_layer;
    float sun = irradiance / opacity;
    float range = distance_moment / opacity;
    vec3 beam = liquid_beam(light, camera_height + range * ray_direction.y);
    vec3 color = light.sky * (0.46 + 0.54 * sun) + light.ground * 0.6
                 + beam * (0.033 + (0.095 + 0.81 * light.single_scattering_phase) * sun);
    float amount = (1.0 - near_layer.a) * opacity * (1.0 - smoothstep(68000.0, 108000.0, range * horizontal_speed));
    float alpha = near_layer.a + amount;
    mean_distance = min(CLOUD_SKY, (near_layer.a * mean_distance + amount * range) / max(0.00001, alpha));
    return vec4(near_layer.rgb + amount * apply_aerial_perspective(color, ray_direction, range), alpha);
}

vec4 trace_cloud_layers(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection, out float mean_distance) {
    vec4 liquid_clouds = trace_liquid_clouds(ray_direction, max_distance, jitter, reflection, mean_distance);
    if (liquid_clouds.a > 0.999 && ray_direction.y > 0.0) return liquid_clouds;
    float ice_distance;
    vec4 ice_clouds = trace_ice_clouds(ray_direction, max_distance, ice_distance);
    if (ice_clouds.a <= 0.0) return liquid_clouds;
    bool behind = mean_distance > 0.0 && ice_distance > mean_distance;
    vec4 combined = behind ? liquid_clouds + (1.0 - liquid_clouds.a) * ice_clouds
                           : ice_clouds + (1.0 - ice_clouds.a) * liquid_clouds;
    float ice_weight = ice_clouds.a * (behind ? 1.0 - liquid_clouds.a : 1.0);
    mean_distance = min(CLOUD_SKY, mix(mean_distance, ice_distance, ice_weight / max(0.0001, combined.a)));
    return combined;
}

// A cloud lost in haze converges to the same atmosphere as an empty ray.
// Retain its opacity so it can still hide the sun, moon and stars.
vec4 trace_clouds(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection, out float mean_distance) {
    vec4 layer = trace_cloud_layers(ray_direction, max_distance, jitter, reflection, mean_distance);
    float prefix = reflection ? 0.0 : air_fog_limit;
    if (layer.a < 0.0001 || mean_distance <= prefix || KV_FOG <= 0.0) return layer;
    float transmission = haze_transmission(ray_direction.y, prefix, mean_distance, viewer_climate());
    vec3 air = atmospheric_radiance(ray_direction, world_sun_direction(), rainStrength);
    layer.rgb = mix(air * layer.a, layer.rgb, transmission);
    return layer;
}
