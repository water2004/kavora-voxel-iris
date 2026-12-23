#include "/lib/core/view.glsl"
// Spherical atmosphere. Distances and density scale heights in km, coefficients in km^-1.
// RGB basis after Hillaire 2020, with a denser aerosol layer for Kavora's low sun.
#ifndef AIR_MODEL_GLSL
#define AIR_MODEL_GLSL
uniform sampler2D airTransmission;
uniform sampler2D airMultiple;
const float AIR_PI = 3.14159265359;
const float PLANET = 6371.0;
const float TOP = 100.0;
const vec3 MOLECULE = (vec3(0.005802, 0.013558, 0.033100) * KV_RAYLEIGH);
const vec3 OZONE = (vec3(0.000650, 0.001881, 0.000085) * KV_OZONE);
const float AEROSOL = (0.017 * KV_AEROSOL);
const float WET_EXTRA = 0.045;
const float ALBEDO = 0.18;

float airHeight() {
    return clamp((cameraPosition.y - 63.0) * 0.001, 0.001, TOP - 0.01);
}

float tangentMu(float altitude_km) {
    return -sqrt(altitude_km * (2.0 * PLANET + altitude_km)) / (PLANET + altitude_km);
}

// Reserve angular resolution at both ends of the sky dome. A square
// mapping in elevation cosine alone gives the final row an eleven-degree
// footprint at zenith and puts a visible ring around the forward lobe.
float skyElevation(float row, float horizon) {
    float zenith_weight = row * row, horizon_weight = (1.0 - row) * (1.0 - row);
    return mix(horizon, 1.0, zenith_weight / (zenith_weight + horizon_weight));
}

float skyRow(float zenith_cosine, float horizon) {
    float zenith_weight = sqrt(max(0.0, zenith_cosine - horizon)),
          horizon_weight = sqrt(max(0.0, 1.0 - zenith_cosine));
    return zenith_weight / (zenith_weight + horizon_weight);
}

// Use factored differences of squares for sea-level observers and short segments.
float altitude(float altitude_km, float zenith_cosine, float distance_km) {
    float radial_distance = PLANET + altitude_km;
    float radius_squared_change = distance_km * (distance_km + 2.0 * radial_distance * zenith_cosine);
    return max(0.0, altitude_km
                        + radius_squared_change
                              / (sqrt(max(0.0, radial_distance * radial_distance + radius_squared_change))
                                 + radial_distance));
}

float topDistance(float altitude_km, float zenith_cosine) {
    float radial_projection = (PLANET + altitude_km) * zenith_cosine;
    float squared_radius_difference = (TOP - altitude_km) * (2.0 * PLANET + TOP + altitude_km);
    float half_chord = sqrt(radial_projection * radial_projection + squared_radius_difference);
    return radial_projection < 0.0 ? half_chord - radial_projection
                                   : squared_radius_difference / max(0.000001, half_chord + radial_projection);
}

float groundDistance(float altitude_km, float zenith_cosine) {
    float radial_projection = -(PLANET + altitude_km) * zenith_cosine;
    float squared_radius_difference = altitude_km * (2.0 * PLANET + altitude_km);
    return squared_radius_difference
           / max(0.000001, radial_projection
                               + sqrt(max(0.0, radial_projection * radial_projection - squared_radius_difference)));
}

vec3 profiles(float altitude_km) {
    return vec3(exp(vec2(-0.125, -1.0 / 1.2) * altitude_km), max(0.0, 1.0 - abs(altitude_km - 25.0) / 15.0));
}

vec3 airExtinction(vec3 density, float rain) {
    return density.x * MOLECULE + density.y * (AEROSOL + WET_EXTRA * rain) + density.z * OZONE;
}

vec3 airScattering(vec3 density, float rain) {
    return density.x * MOLECULE + density.y * (0.9 * (AEROSOL + WET_EXTRA * rain));
}

// Integral of a constant source across one segment, including the small optical depth limit.
vec3 stepWeight(vec3 depth, vec3 through, float segment_length) {
    return segment_length
           * mix(1.0 - 0.5 * depth, (1.0 - through) / max(vec3(1e-6), depth), greaterThan(depth, vec3(0.002)));
}

// Endpoints are texel centres. Horizon rays get the highest angular resolution.
// As in Bruneton's distance mapping, a lookup never crosses the planet shadow.
vec3 clearPath(float altitude_km, float zenith_cosine, float rain) {
    float last = sqrt(altitude_km * (2.0 * PLANET + altitude_km)) + sqrt(TOP * (2.0 * PLANET + TOP));
    float lookup_u = (topDistance(altitude_km, zenith_cosine) - (TOP - altitude_km)) / (last - (TOP - altitude_km));
    vec2 size = textureSize(airTransmission, 0);
    vec2 uv = (clamp(vec2(lookup_u, sqrt(altitude_km / TOP)), 0.0, 1.0) * (size - 1.0) + 0.5) / size;
    vec4 transmittance_sample = textureLod(airTransmission, uv, 0.0);
    return transmittance_sample.rgb * exp(-WET_EXTRA * rain * transmittance_sample.a);
}

// A finite light behind the planet contributes in proportion to the visible cap.
// Use the centre of the exposed chord interval as the effective elevation.
vec3 pathToLight(float altitude_km, float zenith_cosine, float rain, float radius) {
    float edge = tangentMu(altitude_km);
    float gap = zenith_cosine - edge;
    if (gap <= -radius) return vec3(0.0);
    float center = zenith_cosine + 0.5 * max(0.0, radius - gap);
    return smoothstep(-radius, radius, gap) * clearPath(altitude_km, center, rain);
}

vec3 multipleSource(float altitude_km, float zenith_cosine, float rain) {
    // Two adjacent 32x32 endpoints. Keep the horizon at node 12 exactly.
    float lookup_u = (sign(zenith_cosine) * sqrt(abs(zenith_cosine)) * 19.0 + 12.0) / 31.0;
    vec2 size = textureSize(airMultiple, 0);
    vec2 uv =
        (clamp(vec2(lookup_u, sqrt(altitude_km / TOP)), 0.0, 1.0) * (size * vec2(0.5, 1.0) - 1.0) + 0.5) / size;
    if (rain <= 0.0) return textureLod(airMultiple, uv, 0.0).rgb;
    if (rain >= 1.0) return textureLod(airMultiple, uv + vec2(0.5, 0.0), 0.0).rgb;
    return mix(textureLod(airMultiple, uv, 0.0).rgb, textureLod(airMultiple, uv + vec2(0.5, 0.0), 0.0).rgb, rain);
}

// Phase functions normalized over 4 pi. Both direction vectors point away from the eye.
vec2 airPhase(float scatter_cosine, float rain) {
    float anisotropy = mix(0.89, 0.78, rain);
    float inverse_phase_distance =
        inversesqrt(max(0.001, 1.0 + anisotropy * anisotropy - 2.0 * anisotropy * scatter_cosine));
    float rayleigh = (3.0 / (16.0 * AIR_PI)) * (1.0 + scatter_cosine * scatter_cosine);
    float mie = rayleigh * (2.0 * (1.0 - anisotropy * anisotropy) / (2.0 + anisotropy * anisotropy))
                * inverse_phase_distance * inverse_phase_distance * inverse_phase_distance;
    // During rain a diffuse incident field replaces the unresolved fraction
    // of the direct beam. Both kernels retain unit angular integral.
    return mix(vec2(rayleigh, mie), vec2(0.25 / AIR_PI), 0.93 * rain);
}

vec3 airSource(vec3 density, vec2 phase, float rain) {
    return density.x * MOLECULE * phase.x + density.y * (0.9 * (AEROSOL + WET_EXTRA * rain)) * phase.y;
}
#endif
