layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(24, 14, 1);
#include "/lib/sky/air_model.glsl"
#include "/lib/cloud/state.glsl"
layout(rgba16f) uniform writeonly image2D skyViewOut;

// The flux scale is shared with Lambertian scene lighting. Moonlight and
// airglow are exposed for playability under the game's bounded night exposure.
#define FLUX_S vec3(4.74, 4.91, 5.12)
const vec3 FLUX_M = (vec3(0.17, 0.285, 0.43) * KV_MOON);
const vec3 AIRGLOW = vec3(0.0035, 0.007, 0.014);

vec3 skyIntegral(float altitude_km, float zenith_cosine, float azimuth, float light_elevation_sine, float rain) {
    bool ground = zenith_cosine < tangentMu(altitude_km);
    float span = ground ? groundDistance(altitude_km, zenith_cosine) : topDistance(altitude_km, zenith_cosine);
    // Fixed quadratic spacing on either side of closest approach. Above the
    // boundary layer down-looking rays need more samples at the far end.
    float nearPoint = clamp(-(PLANET + altitude_km) * zenith_cosine, 0.0, span);
    float near_root = sqrt(nearPoint);
    float far_root = sqrt(max(0.0, span - nearPoint));
    float scatter_cosine = zenith_cosine * light_elevation_sine
                           + cos(azimuth)
                                 * sqrt(max(0.0, (1.0 - zenith_cosine * zenith_cosine)
                                                     * (1.0 - light_elevation_sine * light_elevation_sine)));
    float veil = overhead_rain();
    vec2 phaseS = airPhase(scatter_cosine, veil);
    vec2 phaseM = airPhase(-scatter_cosine, veil);
    vec3 sum = vec3(0.0), transmittance = vec3(1.0);
    float segment_start = 0.0;
    for (int step_index = 1; step_index <= 28; ++step_index) {
        float signed_root_distance = (near_root + far_root) * (float(step_index) / 28.0) - near_root;
        float segment_end = nearPoint + signed_root_distance * abs(signed_root_distance);
        float midpoint_distance = 0.5 * (segment_start + segment_end);
        float sample_altitude = altitude(altitude_km, zenith_cosine, midpoint_distance);
        vec3 density = profiles(sample_altitude);
        vec3 optical_depth = airExtinction(density, rain) * (segment_end - segment_start);
        vec3 segment_transmittance = exp(-optical_depth);
        float local = ((PLANET + altitude_km) * light_elevation_sine + midpoint_distance * scatter_cosine)
                      / (PLANET + sample_altitude);
        vec3 scatter = airScattering(density, rain);
        vec3 source = vec3(0.0);
        if (light_elevation_sine > -0.4) {
            vec3 direct = airSource(density, phaseS, rain) * pathToLight(sample_altitude, local, rain, 0.006);
            source += FLUX_S * (direct + scatter * multipleSource(sample_altitude, local, rain));
        }
        if (light_elevation_sine < 0.4) {
            vec3 direct = airSource(density, phaseM, rain) * pathToLight(sample_altitude, -local, rain, 0.006);
            source += FLUX_M * (direct + scatter * multipleSource(sample_altitude, -local, rain));
        }
        sum +=
            transmittance * source * stepWeight(optical_depth, segment_transmittance, segment_end - segment_start);
        transmittance *= segment_transmittance;
        segment_start = segment_end;
    }
    if (ground) {
        float ground_light_cosine =
            ((PLANET + altitude_km) * light_elevation_sine + span * scatter_cosine) / PLANET;
        vec3 land = FLUX_S
                    * (max(ground_light_cosine, 0.0) * pathToLight(0.0, ground_light_cosine, rain, 0.006) / AIR_PI
                       + multipleSource(0.0, ground_light_cosine, rain));
        land += FLUX_M
                * (max(-ground_light_cosine, 0.0) * pathToLight(0.0, -ground_light_cosine, rain, 0.006) / AIR_PI
                   + multipleSource(0.0, -ground_light_cosine, rain));
        sum += transmittance * land * ALBEDO;
    }
    sum = mix(sum, vec3(luminance(sum)), 0.68 * veil) * (1.0 - 0.46 * veil);
    return sum + AIRGLOW * (1.0 - smoothstep(-0.15, 0.01, light_elevation_sine)) * (1.0 - 0.6 * veil);
}

// Solar attenuation averaged over the finite vertical extent of the square
// sun. The partial horizon cut is integrated before sampling the lit interval.
vec3 clearBeam(float altitude_km, float zenith_cosine, float rain) {
    float halfY = SUN_RADIUS * sqrt(max(1e-5, 1.0 - zenith_cosine * zenith_cosine));
    float lower_cosine = max(tangentMu(altitude_km), zenith_cosine - halfY);
    float upper_cosine = zenith_cosine + halfY;
    if (lower_cosine >= upper_cosine) return vec3(0.0);
    vec3 beam = vec3(0.0);
    for (int step_index = 0; step_index < 8; ++step_index)
        beam += clearPath(altitude_km, mix(lower_cosine, upper_cosine, (float(step_index) + 0.5) / 8.0), rain);
    return beam * ((upper_cosine - lower_cosine) / (2.0 * halfY * 8.0));
}

// Reuse the spare border for illumination independent of viewing direction.
// No reads from concurrent writes to this image, no per-fragment quadrature.
shared vec4 samplesSky[64];
shared vec3 beams[4];

// Store the direct irradiance at the two ends of the useful twilight arc.
// Both camera and reflection interpolate the same irradiance from skyView.
void store_ice_beams(uint lut_index, float sun_height, float rain) {
    if (lut_index < ICE_SUN_BEAM || lut_index > ICE_MOON_BEAM + 1u) return;
    bool moon = lut_index >= ICE_MOON_BEAM;
    float tilt = lut_index == (moon ? ICE_MOON_BEAM : ICE_SUN_BEAM) ? -ICE_TILT : ICE_TILT;
    float beam_height = (moon ? -sun_height : sun_height) + tilt;
    vec3 flux = moon ? FLUX_M * smoothstep(-ICE_TWILIGHT, 0.14, -sun_height) : FLUX_S;
    // The rain deck lies below the ice. Wet air attenuates sunlight
    // on its way in, but only the view ray crosses the liquid deck.
    imageStore(skyViewOut, ivec2(int(lut_index), 0),
               vec4(flux * clearBeam((ICE_BEAM_ALTITUDE - 63.0) * 0.001, beam_height, rain), 1.0));
}

void prepareLight(float altitude_km, float light_elevation_sine, float rain) {
    uint lane_index = gl_LocalInvocationIndex;
    float veil = overhead_rain();
    store_ice_beams(lane_index, light_elevation_sine, rain);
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
            * vec4(skyIntegral(altitude_km, sin(elevation), sample_azimuth, light_elevation_sine, rain), 1.0);
    }
    samplesSky[lane_index] = weighted_sky;
    if (lane_index <= 3u) {
        float sample_altitude = lane_index < 2u ? altitude_km : 1.15;
        bool moon = (lane_index & 1u) != 0u;
        float overcast = lane_index < 2u ? veil : rain;
        vec3 beam = clearBeam(sample_altitude, moon ? -light_elevation_sine : light_elevation_sine, rain)
                    * (1.0 - 0.93 * overcast) * (moon ? FLUX_M : FLUX_S);
        beams[lane_index] = beam;
        imageStore(skyViewOut, ivec2(lane_index, 0), vec4(beam, 1.0));
    }
    barrier();
    if (lane_index == 0u) {
        vec4 mean = vec4(0.0);
        for (int step_index = 0; step_index < 64; ++step_index)
            mean += samplesSky[step_index];
        vec3 diffuse = mean.rgb / mean.a;
        imageStore(skyViewOut, ivec2(4, 0), vec4(diffuse, 1.0));
        // This term estimates light returned by clouds without tracing a
        // hemisphere per frame. Clear sky has no cloud contribution.
        float cloud_fraction = render_clouds ? saturate(cloud_coverage()) : 0.0;
        vec3 cloud = beams[2] * max(light_elevation_sine, 0.0) + beams[3] * max(-light_elevation_sine, 0.0);
        imageStore(skyViewOut, ivec2(6, 0), vec4(diffuse + (0.082 / AIR_PI) * cloud_fraction * cloud, 1.0));
    }
    if (lane_index == 7u || lane_index == 8u) {
        // Sample the beam at both deck boundaries, converted to km above sea level.
        float height = lane_index == 7u ? CLOUD_BEAM_HEIGHTS.x : CLOUD_BEAM_HEIGHTS.y;
        float sample_altitude = (height - 63.0) * 0.001;
        bool moon = light_elevation_sine < LIQUID_TWILIGHT;
        vec3 flux = moon ? FLUX_M * smoothstep(-LIQUID_TWILIGHT, 0.13, -light_elevation_sine)
                         : FLUX_S * smoothstep(LIQUID_TWILIGHT, LIQUID_TWILIGHT + 0.010, light_elevation_sine);
        // Surface overcast attenuation already includes the storm above
        // the observer. Inside the deck, its resolved optical column
        // accounts for most of that loss, particularly on its upper face.
        float liquid_veil = 1.0 - (lane_index == 8u ? 0.22 : 0.81) * rain;
        imageStore(skyViewOut, ivec2(lane_index, 0),
                   vec4(clearBeam(sample_altitude, moon ? -light_elevation_sine : light_elevation_sine, rain) * flux
                            * liquid_veil,
                        1.0));
    }

    if (lane_index == 5u) {
        vec3 isotropic_radiance = FLUX_S * multipleSource(altitude_km, light_elevation_sine, rain)
                                  + FLUX_M * multipleSource(altitude_km, -light_elevation_sine, rain);
        imageStore(skyViewOut, ivec2(5, 0), vec4(isotropic_radiance * (1.0 - 0.46 * veil), 1.0));
    }
}

void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 lut_size = imageSize(skyViewOut);
    float altitude_km = airHeight();
    float light_elevation_sine = sunDir().y;
    if (all(equal(gl_WorkGroupID.xy, uvec2(0)))) prepareLight(altitude_km, light_elevation_sine, rainStrength);
    if (any(greaterThanEqual(output_pixel, lut_size))) return;
    if (output_pixel.y == 0) {
        if (output_pixel.x >= 13) imageStore(skyViewOut, output_pixel, vec4(0.0));
        return;
    }

    // One half turn suffices under axial symmetry. Reserve a few rows for the
    // ground seen from altitude. The reader blends to the tangent below the skyline.
    float sample_azimuth = AIR_PI * float(output_pixel.x) / float(lut_size.x - 1);
    float horizon = tangentMu(altitude_km);
    float horizon_offset = float(output_pixel.y - 17) / float(output_pixel.y < 17 ? 16 : lut_size.y - 18);
    float zenith_cosine = horizon_offset < 0.0 ? horizon - horizon_offset * horizon_offset * (1.0 + horizon)
                                               : skyElevation(horizon_offset, horizon);
    vec3 radiance = skyIntegral(altitude_km, zenith_cosine, sample_azimuth, light_elevation_sine, rainStrength);
    imageStore(skyViewOut, output_pixel, vec4(radiance, 1.0));
}
