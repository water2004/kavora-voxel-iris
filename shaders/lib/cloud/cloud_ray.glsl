#include "/lib/cloud/source.glsl"
#include "/lib/sky/lightning.glsl"
// Camera and reflection rays share this integrator. Horizontal positions
// are camera-relative. Heights are absolute metres above world zero.
#include "/lib/cloud/cloud_material.glsl"
#include "/lib/cloud/cirrus.glsl"
uniform sampler3D opticalTex;

vec2 opticalDepth(int level, vec2 horizontal_position, float height_cell) {
    vec3 grid_uv = cloud_sample_uvw(level, horizontal_position, height_cell, float(cloud_optical_stride));
    vec2 depth = periodic3D(opticalTex, grid_uv).rg;
    return cloud_depth_scale * depth * depth;
}

// Schneider, Nubis Cubed (2023), notes p. 125 and VoxelCloudSampler.cg.
// RG store curled wisps, BA billows. All channels encode erosion.
// Return (visible extinction, intrinsic density). Softening the near
// clip must not change the sunDir() and sky paths at a fixed world point.
vec2 detailDensity(vec4 cloud_material, vec3 sample_position, float sample_distance) {
    float profile = cloud_material.r;
    if (profile < 0.001) return vec2(0.0);
    float kind = saturate(cloud_material.b / profile);
    float water = saturate(cloud_material.g / profile);
    vec3 point = vec3(sample_position.xz + detailOrigin, sample_position.y);
    float mip_level = log2(1.0 + sample_distance * 0.00058);
    // The skew tilts filaments with the prevailing shear. Whole turns
    // per kilometre keep the wrapped XZ material phase continuous.
    vec3 position_km = point * 0.001;
    vec3 noise_uv = mat3(7.0, -3.0, 1.0, 3.0, 7.0, 2.0, -1.67, -1.42, 7.46) * position_km;
    vec3 large = vec3(cloudGridXZ(0, sample_position.xz) * (1.0 / float(cloud_window_width)), position_km.z);
    vec3 phase = mat3(6.0, -5.0, 2.0, 5.0, 6.0, 5.0, -0.8, 0.8, 2.1) * large;
    // Move the small billows upward through the advected plume. The
    // broader curl shears across them. Whole turns wrap without a seam.
    noise_uv += vec3(1.0, 1.0, -4.0) * updraftTurns;
    phase += vec3(-1.0, 0.0, 1.0) * updraftTurns;
    vec3 folded_phase = abs(2.0 * fract(phase) - 1.0);
    noise_uv += 0.30 * (folded_phase * folded_phase * (3.0 - 2.0 * folded_phase) - 0.5);
    vec4 noise_channels = billow(noise_uv, max(0.0, mip_level - 0.39));
    float profile_root = sqrt(profile);
    float extra = smoothstep(0.16, 0.34, profile) * (1.0 - smoothstep(0.7, 1.7, mip_level));
    float wisp = mix(noise_channels.r, noise_channels.g, mix(profile, profile_root, extra));
    float billow = 0.3 * mix(noise_channels.b, noise_channels.a, sqrt(profile_root));

    float erosion = min(0.999, mix(wisp, billow, kind) * mix(1.13, 1.86, kind));
    float fine = saturate((profile - erosion) / max(0.00001, 1.0 - erosion));
    float scale = water * water;
    scale *= scale;
    float exponent = mix(0.3, 0.6, max(0.00001, scale));
    float intrinsic = pow(fine * scale, exponent);
    if (sample_distance >= 150.0) return vec2(intrinsic);
    float range = saturate((sample_distance - 50.0) * 0.01);
    vec2 fine_noise = abs(2.0 * abs(2.0 * noise_channels.ga - 1.0) - 1.0);
    fine_noise *= fine_noise;
    float detail = mix(1.0 - fine_noise.x * fine_noise.x, fine_noise.y, kind);
    erosion = mix(detail, erosion, 0.9 + 0.1 * range);
    fine = saturate((profile - erosion) / max(0.00001, 1.0 - erosion));
    float visible = pow(fine * scale, exponent * mix(0.5, 1.0, range)) * mix(0.666, 1.0, range);
    return vec2(visible * mix(0.25, 1.0, saturate((sample_distance - 10.0) / 110.0)), intrinsic);
}

vec2 columnAt(vec3 sample_position, int level, float horizontal_distance, float height_cell) {
    vec2 depth = opticalDepth(level, sample_position.xz, height_cell);
    float blend = smoothstep(CLOUD_JOIN[level], CLOUD_END[level], horizontal_distance);
    if (level < cloud_level_count - 1 && blend > 0.0)
        depth = mix(depth, opticalDepth(level + 1, sample_position.xz, height_cell), blend);
    return depth;
}

struct CloudLighting {
    vec3 sun_direction;
    vec3 lower_beam, upper_beam, sky, ground;
    float single_scattering_phase, forward_peak, alignment, multiple_scattering_gain;
};

// Match skyview's irradiance probes. Using the whole simulation
// height here would keep even a sunlit cloud top in the rain shadow.
vec3 liquidBeam(CloudLighting light, float height) {
    float t = saturate((height - CLOUD_BEAM_HEIGHTS.x) / (CLOUD_BEAM_HEIGHTS.y - CLOUD_BEAM_HEIGHTS.x));
    return mix(light.lower_beam, light.upper_beam, t);
}

// The broad sun lobe, forward peak and weak return lobe form a
// normalized angular mixture. The weights and gains below are calibrated
// for the sky irradiance units of this renderer.
CloudLighting cloud_lighting(vec3 ray_direction) {
    vec3 sun = cloudLight();
    float light_cosine = clamp(dot(ray_direction, sun), -1.0, 1.0);
    float wide = 0.96 * pow(1.04 - 0.4 * light_cosine, -1.5);
    float silver = 0.3916 * pow(1.6084 - 1.56 * light_cosine, -1.5);
    float backward = 0.84 * pow(1.16 + 0.8 * light_cosine, -1.5);
    // Redistribute the single-scattering lobe without adding flux.
    float peak = 0.19 * KV_SILVER_LINING;
    float phase = 0.07957747 * ((0.91 - peak) * wide + peak * silver + 0.09 * backward);
    vec3 upper = airLight(4) * KV_SKY;
    // Map the g=.2 HG lobe from its back and forward extrema onto
    // the calibrated secondary scattering gain.
    float secondary = 1.76 + 0.46 * (wide - 0.55555556) * 0.75789474;
    vec3 bounce = ALBEDO * (0.80 * airDiffuse() + directLight() * max(0.0, keyDir().y));
    return CloudLighting(sun, airLight(7), airLight(8), upper, 0.4 * bounce, phase,
                         exp2(-4.8 * (1.0 - light_cosine)), saturate(light_cosine / 0.9), secondary);
}

vec2 sunDensity(vec3 sample_position, float sample_distance) {
    if (sample_position.y <= CLOUD_BASE || sample_position.y >= CLOUD_BASE + CLOUD_EXTENT) return vec2(0.0);
    float horizontal_distance = length(sample_position.xz);
    vec4 mass = materialAt(cloudLevel(horizontal_distance), sample_position.xz, heightCell(sample_position.y),
                           horizontal_distance);
    return vec2(detailDensity(mass, sample_position, max(sample_distance, 150.0)).y, mass.g);
}

vec3 cloud_source_radiance(CloudLighting light, vec3 sample_position, int level, float radius, float height_cell,
                           float density, float profile, float inward, float sample_distance, bool reflection) {
    vec2 column = columnAt(sample_position, level, radius, height_cell);
    float optical_depth = column.x;
    if (reflection) {
        optical_depth += cloud_extinction() * CLOUD_NEAR_SUN * profile;
    } else {
        // Nubis Cubed notes p. 129. The exact short-path quadrature is
        // our fit to high resolution paths through independent plumes.
        // Both estimates integrate a constant field over exactly 48 m.
        vec3 sun = light.sun_direction;
        vec2 local = vec2(density, profile);
        vec2 segment;
        if (cloudQuality == 0) {
            vec2 middle_sample = sunDensity(sample_position + 24.0 * sun, sample_distance);
            segment = 8.0 * local + 24.0 * middle_sample + 16.0 * middle_sample.yy;
        } else {
            vec2 first = sunDensity(sample_position + 14.0 * sun, sample_distance);
            vec2 second = sunDensity(sample_position + 37.0 * sun, sample_distance);
            segment = 6.0 * local + 19.0 * first + 23.0 * second;
        }
        optical_depth += cloud_extinction() * segment.x;

        // When the sun is high, the sky and sun paths nearly coincide.
        // Correct the overhead integral by the local high-frequency residual.
        float delta = mix(14.0 * (density - profile), segment.x - segment.y, saturate(sun.y));
        column.y = max(0.0, column.y + cloud_extinction() * delta);
    }
    vec3 beam = liquidBeam(light, sample_position.y);
    // Our correction for the difference between the low frequency P*W
    // integral and the nonlinear, eroded density near the interface.
    optical_depth *= LIQUID_BEAM_EXTINCTION;
    vec3 power = beam * (1.34 * light.single_scattering_phase * exp(-optical_depth));
    // Page 142. Scattering is progressively more probable inside
    // the profile. Deep, sunward paths attenuate as slowly as exp(-.05 t).
    float decay = mix(0.25, 0.05, light.alignment * inward);
    float multiple_scattering = profile * exp(-decay * optical_depth);
    float gain = KV_CLOUD_SCATTERING * 1.25 * light.multiple_scattering_gain * mix(0.74, 1.0, light.alignment);
    power += beam * (gain * multiple_scattering);
    // Page 150. The sky integral already includes the spectrum of the
    // atmosphere. Apply the overhead column before adding ground return.
    float sky = exp(-mix(0.112, 0.049, rainStrength) * column.y);
    // A fit to the thick-deck limit of two-stream transmission.
    // The linear term is 3/4*(1-g) with g=.85. Suppress the thin path
    // already represented by the directed and forward lobes.
    float deck = deck_fraction();
    float path = column.y;
    float diffuse = (1.0 - exp(-0.22 * path)) / (1.0 + 0.1125 * path);
    power += light.upper_beam * (KV_CLOUD_SCATTERING * deck * max(0.0, light.sun_direction.y) * 0.19 * diffuse);
    power += light.sky * (sqrt(max(0.0, 1.0 - profile)) * sky);
    return power + KV_CLOUD_BOUNCE * light.ground * (1.0 - 0.63 * profile);
}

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
    float minimum_step = cloudQuality == 2 ? 1.75 : cloudQuality == 1 ? 3.85 : 4.60;
    float step_scale = (cloudQuality == 2 ? 0.00435 : cloudQuality == 1 ? 0.0095 : 0.0108) / viewMagnification();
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
        int cascade = cloudLevel(radius);
        float height_cell = heightCell(sample_position.y);
        // Query the actual stratified sample. Positive clearance certifies
        // both a zero contribution here and an unoccupied interval ahead.
        float empty_distance = emptyStep(cascade, sample_position.xz, height_cell, inverse_speed, axis_sign);
        if (cascade < cloud_level_count - 1 && empty_distance > 0.0) {
            // Start testing the next torus slightly before the exact
            // join to cover float roundoff at kilometre distances.
            float join = CLOUD_JOIN[cascade] - 0.004;
            if (radius >= join)
                empty_distance = min(empty_distance, emptyStep(cascade + 1, sample_position.xz, height_cell,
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
        vec4 mass = materialAt(cascade, sample_position.xz, height_cell, radius);
        if (mass.r < 0.001) continue;
        vec2 density = reflection ? vec2(mass.g) : detailDensity(mass, sample_position, sample_distance);
        float visible_density = density.x;
        if (visible_density < 0.0005) continue;
        float absorbed = transmittance * (1.0 - exp(-cloud_extinction() * step_length * visible_density));
        vec3 source = cloud_source_radiance(light, sample_position, cascade, radius, height_cell, density.y, mass.g,
                                            mass.a, sample_distance, reflection);
        if (!reflection && flash_active()) {
            vec3 offset = sample_position - vec3(0.0, camera_height, 0.0);
            float scattering = cloud_discharge_light(offset);
            source += arc_color * (scattering * (0.46 + 0.54 * mass.a));
        }
        energy += absorbed * source;
        distance_moment += absorbed * sample_distance;
        transmittance -= absorbed;
        if (transmittance < transmittance_cutoff) break;
    }
    float alpha = 1.0 - transmittance;
    if (alpha < 0.0001) return vec4(0.0);
    mean_distance = distance_moment / alpha;
    return vec4(airPerspective(energy / alpha, ray_direction, mean_distance) * alpha, alpha);
}

uniform sampler3D outerTex;

// Keep marching the original ray beyond the detailed rings. The two
// representations overlap between 21 and 24 km. Only a true sky ray
// can travel past the sentinel used by the half-float depth guides.
// Beyond the last detailed grid, integrate the lower-resolution field.
vec4 traceCumulus(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection, out float mean_distance) {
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
    vec2 shift = cloudResidual[outer_level].xy;
    vec2 origin = vec2(wrapped_outer_column(outer_center()));
    float pitch = cloudResidual[outer_level].w * 0.5;
    float transmittance = 1.0, distance_moment = 0.0, irradiance = 0.0;
    float phase = jitter.y;
    for (int step_index = 0; step_index < 180 && ray_distance < exit_distance; step_index++) {
        float step_length = min(exit_distance - ray_distance,
                                min(335.0 + 0.012 * ray_distance, 148.0 / max(0.001, abs(ray_direction.y))));
        float sample_distance = ray_distance + step_length * phase;
        float sample_height = camera_height + sample_distance * ray_direction.y;
        float height_cell = heightCell(sample_height);
        vec2 grid = origin + (shift + ray_direction.xz * sample_distance) * pitch;
        float layer = clamp(height_cell / outer_height_stride, 0.5, float(outer_layers) - 0.5);
        vec3 outer_uv = vec3(grid, layer) / outer_atlas_size;
        vec2 outer_sample = periodic3D(outerTex, outer_uv).rg;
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
    vec3 beam = liquidBeam(light, camera_height + range * ray_direction.y);
    vec3 color = light.sky * (0.46 + 0.54 * sun) + light.ground * 0.6
                 + beam * (0.033 + (0.095 + 0.81 * light.single_scattering_phase) * sun);
    float amount = (1.0 - near_layer.a) * opacity * (1.0 - smoothstep(68000.0, 108000.0, range * horizontal_speed));
    float alpha = near_layer.a + amount;
    mean_distance = min(CLOUD_SKY, (near_layer.a * mean_distance + amount * range) / max(0.00001, alpha));
    return vec4(near_layer.rgb + amount * airPerspective(color, ray_direction, range), alpha);
}

vec4 traceDecks(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection, out float mean_distance) {
    vec4 liquid_clouds = traceCumulus(ray_direction, max_distance, jitter, reflection, mean_distance);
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

// Weight the haze by the cloud opacity just as the pipeline weights
// the unoccluded background by its complementary transmittance.
vec4 traceClouds(vec3 ray_direction, float max_distance, vec2 jitter, bool reflection, out float mean_distance) {
    vec4 layer = traceDecks(ray_direction, max_distance, jitter, reflection, mean_distance);
    if (layer.a < 0.0001) return layer;
    layer.rgb =
        layer.a * beyondFroxels(layer.rgb / layer.a, ray_direction, mean_distance, cameraPosition.y, reflection);
    return layer;
}
