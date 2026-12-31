layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(24, 14, 1);
#include "/lib/sky/air_model.glsl"
#include "/lib/sky/view_layout.glsl"
#include "/lib/cloud/state.glsl"
layout(rgba16f) uniform writeonly image2D skyViewOut;

// The flux scale is shared with Lambertian scene lighting. Moonlight and
// airglow are exposed for playability under the game's bounded night exposure.
const vec3 solar_flux = vec3(4.74, 4.91, 5.12);
const vec3 lunar_flux = (vec3(0.17, 0.285, 0.43) * KV_MOON);
const vec3 AIRGLOW = vec3(0.0035, 0.007, 0.014);

vec3 integrate_sky_radiance(float altitude_km, float zenith_cosine, float azimuth, float light_elevation_sine, float rain) {
    bool ground = zenith_cosine < horizon_cosine(altitude_km);
    float span = ground ? distance_to_ground_km(altitude_km, zenith_cosine) : distance_to_space_km(altitude_km, zenith_cosine);
    // Fixed quadratic spacing on either side of closest approach. Above the
    // boundary layer down-looking rays need more samples at the far end.
    float closest_approach_km = clamp(-(planet_radius_km + altitude_km) * zenith_cosine, 0.0, span);
    float near_root = sqrt(closest_approach_km);
    float far_root = sqrt(max(0.0, span - closest_approach_km));
    float scatter_cosine = zenith_cosine * light_elevation_sine
                           + cos(azimuth)
                                 * sqrt(max(0.0, (1.0 - zenith_cosine * zenith_cosine)
                                                     * (1.0 - light_elevation_sine * light_elevation_sine)));
    float veil = overhead_rain();
    vec2 sun_phase_weights = air_phase(scatter_cosine, veil);
    vec2 moon_phase_weights = air_phase(-scatter_cosine, veil);
    vec3 sum = vec3(0.0), transmittance = vec3(1.0);
    float segment_start = 0.0;
    for (int step_index = 1; step_index <= 28; ++step_index) {
        float signed_root_distance = (near_root + far_root) * (float(step_index) / 28.0) - near_root;
        float segment_end = closest_approach_km + signed_root_distance * abs(signed_root_distance);
        float midpoint_distance = 0.5 * (segment_start + segment_end);
        float sample_altitude = ray_altitude_km(altitude_km, zenith_cosine, midpoint_distance);
        vec3 density = air_density_profile(sample_altitude);
        vec3 optical_depth = air_extinction(density, rain) * (segment_end - segment_start);
        vec3 segment_transmittance = exp(-optical_depth);
        float local_light_cosine = ((planet_radius_km + altitude_km) * light_elevation_sine
                                    + midpoint_distance * scatter_cosine) / (planet_radius_km + sample_altitude);
        vec3 scatter = air_scattering(density, rain);
        vec3 source = vec3(0.0);
        if (light_elevation_sine > -0.4) {
            vec3 direct = air_scattering_source(density, sun_phase_weights, rain)
                          * transmittance_to_light(sample_altitude, local_light_cosine, rain, 0.006);
            source += solar_flux * (direct + scatter * multiple_scattering_source(sample_altitude, local_light_cosine, rain));
        }
        if (light_elevation_sine < 0.4) {
            vec3 direct = air_scattering_source(density, moon_phase_weights, rain)
                          * transmittance_to_light(sample_altitude, -local_light_cosine, rain, 0.006);
            source += lunar_flux * (direct + scatter * multiple_scattering_source(sample_altitude, -local_light_cosine, rain));
        }
        sum +=
            transmittance * source * scattering_step_weight(optical_depth, segment_transmittance, segment_end - segment_start);
        transmittance *= segment_transmittance;
        segment_start = segment_end;
    }
    if (ground) {
        float ground_light_cosine =
            ((planet_radius_km + altitude_km) * light_elevation_sine + span * scatter_cosine) / planet_radius_km;
        vec3 land = solar_flux
                    * (max(ground_light_cosine, 0.0) * transmittance_to_light(0.0, ground_light_cosine, rain, 0.006) / AIR_PI
                       + multiple_scattering_source(0.0, ground_light_cosine, rain));
        land += lunar_flux
                * (max(-ground_light_cosine, 0.0) * transmittance_to_light(0.0, -ground_light_cosine, rain, 0.006) / AIR_PI
                   + multiple_scattering_source(0.0, -ground_light_cosine, rain));
        sum += transmittance * land * ground_albedo;
    }
    sum = mix(sum, vec3(luminance(sum)), 0.68 * veil) * (1.0 - 0.46 * veil);
    return sum + AIRGLOW * (1.0 - smoothstep(-0.15, 0.01, light_elevation_sine)) * (1.0 - 0.6 * veil);
}

// Solar attenuation averaged over the finite vertical extent of the square
// sun. The partial horizon cut is integrated before sampling the lit interval.
vec3 integrate_clear_beam(float altitude_km, float zenith_cosine, float rain) {
    float disc_half_height = SUN_RADIUS * sqrt(max(1e-5, 1.0 - zenith_cosine * zenith_cosine));
    float lower_cosine = max(horizon_cosine(altitude_km), zenith_cosine - disc_half_height);
    float upper_cosine = zenith_cosine + disc_half_height;
    if (lower_cosine >= upper_cosine) return vec3(0.0);
    vec3 beam = vec3(0.0);
    for (int step_index = 0; step_index < 8; ++step_index)
        beam += clear_air_transmittance(altitude_km, mix(lower_cosine, upper_cosine, (float(step_index) + 0.5) / 8.0), rain);
    return beam * ((upper_cosine - lower_cosine) / (2.0 * disc_half_height * 8.0));
}

// Reuse the spare border for illumination independent of viewing direction.
// No reads from concurrent writes to this image, no per-fragment quadrature.
shared vec4 sky_quadrature[64];
shared vec3 beams[4];

// Store the direct irradiance at the two ends of the useful twilight arc.
// Both camera and reflection interpolate the same irradiance from skyView.
void store_ice_beams(int lut_index, float sun_height, float rain) {
    if (lut_index < ice_sun_pair || lut_index > ice_moon_pair + 1) return;
    bool moon = lut_index >= ice_moon_pair;
    float tilt = lut_index == (moon ? ice_moon_pair : ice_sun_pair) ? -ICE_TILT : ICE_TILT;
    float beam_height = (moon ? -sun_height : sun_height) + tilt;
    vec3 flux = moon ? lunar_flux * smoothstep(-ICE_TWILIGHT, 0.14, -sun_height) : solar_flux;
    // The rain deck lies below the ice. Wet air attenuates sunlight
    // on its way in, but only the view ray crosses the liquid deck.
    imageStore(skyViewOut, ivec2(lut_index, 0),
               vec4(flux * integrate_clear_beam((ICE_BEAM_ALTITUDE - 63.0) * 0.001, beam_height, rain), 1.0));
}

void build_sky_probes(float altitude_km, float light_elevation_sine, float rain) {
    uint lane_index = gl_LocalInvocationIndex;
    float veil = overhead_rain();
    store_ice_beams(int(lane_index), light_elevation_sine, rain);
    // Deterministic 16x16 quadrature of E_sky/pi. The elevation measure is
    // mu dmu, and a cosine warp resolves both forward scattering lobes.
    vec4 weighted_sky = vec4(0.0);
    float azimuth = (float(lane_index % 16u) + 0.5) * (AIR_PI / 16.0);
    float sample_azimuth = 0.5 * AIR_PI * (1.0 - cos(azimuth));
    for (int sample_index = 0; sample_index < 4; ++sample_index) {
        float elevation = (float(lane_index / 16u) + 0.5 + float(sample_index) * 4.0) * (AIR_PI / 32.0);
        float weight = sin(azimuth) * sin(2.0 * elevation);
        weighted_sky +=
            weight
            * vec4(integrate_sky_radiance(altitude_km, sin(elevation), sample_azimuth, light_elevation_sine, rain), 1.0);
    }
    sky_quadrature[lane_index] = weighted_sky;
    if (lane_index <= uint(moon_at_deck)) {
        float sample_altitude = lane_index < uint(sun_at_deck) ? altitude_km : 1.15;
        bool moon = (lane_index & 1u) != 0u;
        float overcast = lane_index < uint(sun_at_deck) ? veil : rain;
        vec3 beam = integrate_clear_beam(sample_altitude, moon ? -light_elevation_sine : light_elevation_sine, rain)
                    * (1.0 - 0.93 * overcast) * (moon ? lunar_flux : solar_flux);
        beams[lane_index] = beam;
        imageStore(skyViewOut, ivec2(lane_index, 0), vec4(beam, 1.0));
    }
    barrier();
    if (lane_index == 0u) {
        vec4 mean = vec4(0.0);
        for (int step_index = 0; step_index < 64; ++step_index)
            mean += sky_quadrature[step_index];
        vec3 diffuse = mean.rgb / mean.a;
        imageStore(skyViewOut, ivec2(clear_sky_diffuse, 0), vec4(diffuse, 1.0));
        // This term estimates light returned by clouds without tracing a
        // hemisphere per frame. Clear sky has no cloud contribution.
        float cloud_fraction = render_clouds ? saturate(cloud_coverage()) : 0.0;
        vec3 cloud = beams[sun_at_deck] * max(light_elevation_sine, 0.0)
                     + beams[moon_at_deck] * max(-light_elevation_sine, 0.0);
        imageStore(skyViewOut, ivec2(all_sky_diffuse, 0), vec4(diffuse + (0.082 / AIR_PI) * cloud_fraction * cloud, 1.0));
    }
    if (lane_index == uint(lower_liquid_beam) || lane_index == uint(upper_liquid_beam)) {
        // Sample the beam at both deck boundaries, converted to km above sea level.
        float height = lane_index == uint(lower_liquid_beam) ? CLOUD_BEAM_HEIGHTS.x : CLOUD_BEAM_HEIGHTS.y;
        float sample_altitude = (height - 63.0) * 0.001;
        bool moon = light_elevation_sine < LIQUID_TWILIGHT;
        vec3 flux = moon ? lunar_flux * smoothstep(-LIQUID_TWILIGHT, 0.13, -light_elevation_sine)
                         : solar_flux * smoothstep(LIQUID_TWILIGHT, LIQUID_TWILIGHT + 0.010, light_elevation_sine);
        // Surface overcast attenuation already includes the storm above
        // the observer. Inside the deck, its resolved optical column
        // accounts for most of that loss, particularly on its upper face.
        float liquid_veil = 1.0 - (lane_index == uint(upper_liquid_beam) ? 0.22 : 0.81) * rain;
        imageStore(skyViewOut, ivec2(lane_index, 0),
                   vec4(integrate_clear_beam(sample_altitude, moon ? -light_elevation_sine : light_elevation_sine, rain) * flux
                            * liquid_veil,
                        1.0));
    }

    if (lane_index == uint(air_multiple_scattering)) {
        vec3 isotropic_radiance = solar_flux * multiple_scattering_source(altitude_km, light_elevation_sine, rain)
                                  + lunar_flux * multiple_scattering_source(altitude_km, -light_elevation_sine, rain);
        imageStore(skyViewOut, ivec2(air_multiple_scattering, 0), vec4(isotropic_radiance * (1.0 - 0.46 * veil), 1.0));
    }
}

void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 lut_size = imageSize(skyViewOut);
    float altitude_km = eye_altitude_km();
    float light_elevation_sine = world_sun_direction().y;
    if (all(equal(gl_WorkGroupID.xy, uvec2(0)))) build_sky_probes(altitude_km, light_elevation_sine, rainStrength);
    if (any(greaterThanEqual(output_pixel, lut_size))) return;
    if (output_pixel.y == 0) {
        if (output_pixel.x >= atmosphere_probe_count) imageStore(skyViewOut, output_pixel, vec4(0.0));
        return;
    }

    // One half turn suffices under axial symmetry. Reserve a few rows for the
    // ground seen from altitude. The reader blends to the tangent below the skyline.
    float sample_azimuth = AIR_PI * float(output_pixel.x) / float(lut_size.x - 1);
    float horizon = horizon_cosine(altitude_km);
    int sky_rows = lut_size.y - sky_horizon_row - 1;
    float horizon_offset = float(output_pixel.y - sky_horizon_row)
                           / float(output_pixel.y < sky_horizon_row ? sky_ground_rows : sky_rows);
    float zenith_cosine = horizon_offset < 0.0 ? horizon - horizon_offset * horizon_offset * (1.0 + horizon)
                                               : sky_elevation_cosine(horizon_offset, horizon);
    vec3 radiance = integrate_sky_radiance(altitude_km, zenith_cosine, sample_azimuth, light_elevation_sine, rainStrength);
    imageStore(skyViewOut, output_pixel, vec4(radiance, 1.0));
}
