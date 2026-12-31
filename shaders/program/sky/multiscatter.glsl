layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(8, 4, 1);
#include "/lib/sky/air_model.glsl"
layout(rgba16f) uniform writeonly image2D multiOut;

// Isotropic higher orders after Hillaire 2020. Average the direct single-scatter
// source and the response to unit isotropic illumination on the same directions.
void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 lut_size = imageSize(multiOut);
    if (any(greaterThanEqual(output_pixel, lut_size))) return;
    int width = lut_size.x / 2;
    float rain = float(output_pixel.x / width);
    vec2 uv = vec2(output_pixel.x % width, output_pixel.y) / vec2(width - 1, lut_size.y - 1);
    float altitude_km = atmosphere_top_km * uv.y * uv.y;
    float encoded_light_angle = (uv.x * 31.0 - 12.0) / 19.0;
    float light_zenith_cosine = encoded_light_angle * abs(encoded_light_angle);
    float horizontal_light = sqrt(max(0.0, 1.0 - light_zenith_cosine * light_zenith_cosine));
    vec3 source = vec3(0.0), feedback = vec3(0.0);
    // Integrate uniformly in solid angle, concentrating nodes near the horizon.
    // Reflection symmetry halves the required azimuth range.
    float horizon = horizon_cosine(altitude_km);
    for (int direction_index = 0; direction_index < 16; ++direction_index) {
        float horizon_offset = (float(direction_index) + 0.5) / 8.0 - 1.0;
        bool ground = horizon_offset < 0.0;
        float side = ground ? 1.0 + horizon : 1.0 - horizon;
        float zenith_cosine = horizon + horizon_offset * abs(horizon_offset) * side;
        float weight = abs(horizon_offset) * side / (8.0 * 4.0);
        float span = ground ? distance_to_ground_km(altitude_km, zenith_cosine) : distance_to_space_km(altitude_km, zenith_cosine);
        vec4 scatter_cosine = zenith_cosine * light_zenith_cosine
                              + horizontal_light * sqrt(1.0 - zenith_cosine * zenith_cosine)
                                    * vec4(0.9238795, 0.3826834, -0.3826834, -0.9238795);
        vec3 transmittance = vec3(1.0);
        float segment_start = 0.0;
        for (int step_index = 1; step_index <= 20; ++step_index) {
            float step_fraction = float(step_index) / 20.0;
            float segment_end =
                span * (ground ? step_fraction * (2.0 - step_fraction) : step_fraction * step_fraction);
            float midpoint_distance = 0.5 * (segment_start + segment_end);
            float sample_altitude = ray_altitude_km(altitude_km, zenith_cosine, midpoint_distance);
            vec3 density = air_density_profile(sample_altitude);
            vec3 optical_depth = air_extinction(density, rain) * (segment_end - segment_start);
            vec3 segment_transmittance = exp(-optical_depth);
            vec3 kappa = transmittance * air_scattering(density, rain)
                         * scattering_step_weight(optical_depth, segment_transmittance, segment_end - segment_start);
            vec4 local_light_cosine = ((planet_radius_km + altitude_km) * light_zenith_cosine
                                       + midpoint_distance * scatter_cosine) / (planet_radius_km + sample_altitude);
            vec3 incident = vec3(0.0);
            for (int azimuth_index = 0; azimuth_index < 4; ++azimuth_index)
                incident += transmittance_to_light(sample_altitude, local_light_cosine[azimuth_index], rain, 0.00465);
            source += weight * kappa * incident * (0.25 / AIR_PI);
            feedback += weight * 4.0 * kappa;
            transmittance *= segment_transmittance;
            segment_start = segment_end;
        }
        if (ground) {
            vec4 local_light_cosine = ((planet_radius_km + altitude_km) * light_zenith_cosine
                                       + span * scatter_cosine) / planet_radius_km;
            for (int azimuth_index = 0; azimuth_index < 4; ++azimuth_index) {
                float cosine = max(local_light_cosine[azimuth_index], 0.0);
                source += weight * transmittance * (ground_albedo / AIR_PI) * cosine
                          * transmittance_to_light(0.0, local_light_cosine[azimuth_index], rain, 0.00465);
            }
            feedback += weight * 4.0 * transmittance * ground_albedo;
        }
    }
    float peak = max(feedback.x, max(feedback.y, feedback.z));
    imageStore(multiOut, output_pixel, vec4(source / max(1.0 - feedback, vec3(0.001)), peak));
}
