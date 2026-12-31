layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(32, 12, 1);
#include "/lib/sky/air_model.glsl"

// RGB stores dry transmittance to space, including aerosol extinction.
// Alpha holds the aerosol column so rain can change between lookups.
layout(rgba16f) uniform writeonly image2D transOut;

void main() {
    ivec2 pixel_xy = ivec2(gl_GlobalInvocationID.xy);
    ivec2 lut_size = imageSize(transOut);
    if (any(greaterThanEqual(pixel_xy, lut_size))) return;

    vec2 lut_uv = vec2(pixel_xy) / vec2(lut_size - 1);
    float altitude_km = atmosphere_top_km * lut_uv.y * lut_uv.y;
    vec2 limits = clear_path_limits_km(altitude_km);
    float ray_length_km = mix(limits.x, limits.y, lut_uv.x);
    float radius_diff_sq = atmosphere_radius_delta_squared(altitude_km);
    float cos_zenith = (radius_diff_sq - ray_length_km * ray_length_km)
                       / max(0.000001, 2.0 * (planet_radius_km + altitude_km) * ray_length_km);

    // 2-point Gauss-Legendre quadrature over 32 quadratic-spaced segments resolves both
    // the thin low-altitude aerosol layer and long grazing paths to the horizon.
    vec3 optical_column = vec3(0.0);
    float seg_start = 0.0;
    for (int step_idx = 1; step_idx <= 32; ++step_idx) {
        float step_fraction = float(step_idx) / 32.0;
        float seg_end = step_fraction * step_fraction * ray_length_km;
        vec2 gauss_dist = seg_start + (seg_end - seg_start) * vec2(0.211324865, 0.788675135);
        optical_column += 0.5 * (seg_end - seg_start)
                          * (air_density_profile(ray_altitude_km(altitude_km, cos_zenith, gauss_dist.x))
                             + air_density_profile(ray_altitude_km(altitude_km, cos_zenith, gauss_dist.y)));
        seg_start = seg_end;
    }

    imageStore(transOut, pixel_xy, vec4(exp(-air_extinction(optical_column, 0.0)), optical_column.y));
}
