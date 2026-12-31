#include "/lib/cloud/cloud_material.glsl"
#include "/lib/cloud/mips.glsl"

// A point on the viewing ray uses eye-relative XZ and absolute altitude.
// Keep the chosen cascade and its stretched vertical coordinate together
// for clearance, material and optical-depth samples.
struct CloudPoint {
    vec3 position;
    float distance_to_eye;
    float radius;
    int level;
    float height_cell;
};

struct LiquidDensity {
    float visible;    // fades at the near plane
    float intrinsic;  // shadowing stays anchored to the cloud
};

uniform sampler3D opticalTex;

vec2 fetch_optical_depth(int level, vec2 horizontal_position, float height_cell) {
    vec3 grid_uv = cloud_sample_uvw(level, horizontal_position, height_cell, float(cloud_optical_stride));
    vec2 depth = sample_periodic_xz(opticalTex, grid_uv).rg;
    return cloud_depth_scale * depth * depth;
}

// Schneider, Nubis Cubed (2023), notes p. 125 and VoxelCloudSampler.cg.
// RG store curled wisps, BA billows. All channels encode erosion.
// Return (visible extinction, intrinsic density). Softening the near
// clip must not change the solar and sky paths at a fixed world point.
LiquidDensity erode_cloud(vec4 cloud_material, vec3 sample_position, float sample_distance) {
    float profile = cloud_material.r;
    if (profile < 0.001) return LiquidDensity(0.0, 0.0);
    float kind = saturate(cloud_material.b / profile);
    float water = saturate(cloud_material.g / profile);
    vec3 point = vec3(sample_position.xz + detail_origin_xz, sample_position.y);
    float mip_level = log2(1.0 + sample_distance * 0.00058);
    // The skew tilts filaments with the prevailing shear. Whole turns
    // per kilometre keep the wrapped XZ material phase continuous.
    vec3 position_km = point * 0.001;
    vec3 noise_uv = mat3(7.0, -3.0, 1.0, 3.0, 7.0, 2.0, -1.67, -1.42, 7.46) * position_km;
    vec3 large = vec3(cloud_grid_xz(0, sample_position.xz) * (1.0 / float(cloud_window_width)), position_km.z);
    vec3 phase = mat3(6.0, -5.0, 2.0, 5.0, 6.0, 5.0, -0.8, 0.8, 2.1) * large;
    // Move the small billows upward through the advected plume. The
    // broader curl shears across them. Whole turns wrap without a seam.
    noise_uv += vec3(1.0, 1.0, -4.0) * updraft_turns;
    phase += vec3(-1.0, 0.0, 1.0) * updraft_turns;
    vec3 folded_phase = abs(2.0 * fract(phase) - 1.0);
    noise_uv += 0.30 * (folded_phase * folded_phase * (3.0 - 2.0 * folded_phase) - 0.5);
    vec4 noise_channels = sample_billow_noise(noise_uv, max(0.0, mip_level - 0.39));
    float profile_root = sqrt(profile);
    float extra = smoothstep(0.16, 0.34, profile) * (1.0 - smoothstep(0.7, 1.7, mip_level));
    float wisp = mix(noise_channels.r, noise_channels.g, mix(profile, profile_root, extra));
    float billow_erosion = 0.3 * mix(noise_channels.b, noise_channels.a, sqrt(profile_root));

    float erosion = min(0.999, mix(wisp, billow_erosion, kind) * mix(1.13, 1.86, kind));
    float fine = saturate((profile - erosion) / max(0.00001, 1.0 - erosion));
    float scale = water * water;
    scale *= scale;
    float exponent = mix(0.3, 0.6, max(0.00001, scale));
    float intrinsic = pow(fine * scale, exponent);
    if (sample_distance >= 150.0) return LiquidDensity(intrinsic, intrinsic);
    float range = saturate((sample_distance - 50.0) * 0.01);
    vec2 fine_noise = abs(2.0 * abs(2.0 * noise_channels.ga - 1.0) - 1.0);
    fine_noise *= fine_noise;
    float detail = mix(1.0 - fine_noise.x * fine_noise.x, fine_noise.y, kind);
    erosion = mix(detail, erosion, 0.9 + 0.1 * range);
    fine = saturate((profile - erosion) / max(0.00001, 1.0 - erosion));
    float visible = pow(fine * scale, exponent * mix(0.5, 1.0, range)) * mix(0.666, 1.0, range);
    return LiquidDensity(visible * mix(0.25, 1.0, saturate((sample_distance - 10.0) / 110.0)), intrinsic);
}

vec2 sample_optical_depth(CloudPoint point) {
    int level = point.level;
    vec2 depth = fetch_optical_depth(level, point.position.xz, point.height_cell);
    float blend = smoothstep(CLOUD_JOIN[level], CLOUD_END[level], point.radius);
    if (level < cloud_level_count - 1 && blend > 0.0)
        depth = mix(depth, fetch_optical_depth(level + 1, point.position.xz, point.height_cell), blend);
    return depth;
}

struct CloudLighting {
    vec3 sun_direction;
    vec3 lower_beam, upper_beam, sky, ground;
    float single_scattering_phase, forward_peak, alignment, multiple_scattering_gain;
};

// Match skyview's irradiance probes. Using the whole simulation
// height here would keep even a sunlit cloud top in the rain shadow.
vec3 liquid_beam(CloudLighting light, float height) {
    float fraction = saturate((height - CLOUD_BEAM_HEIGHTS.x) / (CLOUD_BEAM_HEIGHTS.y - CLOUD_BEAM_HEIGHTS.x));
    return mix(light.lower_beam, light.upper_beam, fraction);
}

// The broad sun lobe, forward peak and weak return lobe form a
// normalized angular mixture. The weights and gains below are calibrated
// for the sky irradiance units of this renderer.
CloudLighting cloud_lighting(vec3 ray_direction) {
    vec3 sun = cloud_light_direction();
    float light_cosine = clamp(dot(ray_direction, sun), -1.0, 1.0);
    float wide = 0.96 * pow(1.04 - 0.4 * light_cosine, -1.5);
    float silver = 0.3916 * pow(1.6084 - 1.56 * light_cosine, -1.5);
    float backward = 0.84 * pow(1.16 + 0.8 * light_cosine, -1.5);
    // Redistribute the single-scattering lobe without adding flux.
    float peak = 0.19 * KV_SILVER_LINING;
    float phase = 0.07957747 * ((0.91 - peak) * wide + peak * silver + 0.09 * backward);
    vec3 upper = sky_probe(clear_sky_diffuse) * KV_SKY;
    // Map the g=.2 HG lobe from its back and forward extrema onto
    // the calibrated secondary scattering gain.
    float secondary = 1.76 + 0.46 * (wide - 0.55555556) * 0.75789474;
    vec3 bounce = ground_albedo * (0.80 * diffuse_air_light() + eye_beam_over_pi() * max(0.0, key_light_direction().y));
    return CloudLighting(sun, sky_probe(lower_liquid_beam), sky_probe(upper_liquid_beam), upper, 0.4 * bounce, phase,
                         exp2(-4.8 * (1.0 - light_cosine)), saturate(light_cosine / 0.9), secondary);
}

vec2 sun_path_density(vec3 sample_position, float sample_distance) {
    if (sample_position.y <= CLOUD_BASE || sample_position.y >= CLOUD_BASE + CLOUD_EXTENT) return vec2(0.0);
    float horizontal_distance = length(sample_position.xz);
    vec4 mass = sample_cloud_material(cloud_cascade(horizontal_distance), sample_position.xz, cloud_height_cell(sample_position.y),
                           horizontal_distance);
    return vec2(erode_cloud(mass, sample_position, max(sample_distance, 150.0)).intrinsic, bulk_water_density(mass));
}

vec3 cloud_source_radiance(CloudLighting light, CloudPoint point, vec4 material,
                           float intrinsic_density, bool reflection) {
    float water = bulk_water_density(material);
    float interior_depth = material.a;
    vec2 column = sample_optical_depth(point);
    float optical_depth = column.x;
    if (reflection) {
        optical_depth += cloud_extinction() * CLOUD_NEAR_SUN * water;
    } else {
        // Nubis Cubed notes p. 129. The exact short-path quadrature is
        // our fit to high resolution paths through independent plumes.
        // Both estimates integrate a constant field over exactly 48 m.
        vec3 sun = light.sun_direction;
        vec2 local = vec2(intrinsic_density, water);
        vec2 segment;
        if (cloud_quality == 0) {
            vec2 middle_sample = sun_path_density(point.position + 24.0 * sun, point.distance_to_eye);
            segment = 8.0 * local + 24.0 * middle_sample + 16.0 * middle_sample.yy;
        } else {
            vec2 first = sun_path_density(point.position + 14.0 * sun, point.distance_to_eye);
            vec2 second = sun_path_density(point.position + 37.0 * sun, point.distance_to_eye);
            segment = 6.0 * local + 19.0 * first + 23.0 * second;
        }
        optical_depth += cloud_extinction() * segment.x;

        // When the sun is high, the sky and sun paths nearly coincide.
        // Correct the overhead integral by the local high-frequency residual.
        float delta = mix(14.0 * (intrinsic_density - water), segment.x - segment.y, saturate(sun.y));
        column.y = max(0.0, column.y + cloud_extinction() * delta);
    }
    vec3 beam = liquid_beam(light, point.position.y);
    // Our correction for the difference between the low frequency P*W
    // integral and the nonlinear, eroded density near the interface.
    optical_depth *= LIQUID_BEAM_EXTINCTION;
    vec3 power = beam * (1.34 * light.single_scattering_phase * exp(-optical_depth));
    // Page 142. Scattering is progressively more probable inside
    // the profile. Deep, sunward paths attenuate as slowly as exp(-.05 t).
    float decay = mix(0.25, 0.05, light.alignment * interior_depth);
    float multiple_scattering = water * exp(-decay * optical_depth);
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
    power += light.sky * (sqrt(max(0.0, 1.0 - water)) * sky);
    return power + KV_CLOUD_BOUNCE * light.ground * (1.0 - 0.63 * water);
}
