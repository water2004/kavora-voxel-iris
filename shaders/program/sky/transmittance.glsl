layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(32, 12, 1);
#include "/lib/sky/air_model.glsl"

// Precomputes the atmospheric optical transmittance lookup table (altitude x view-zenith).
// RGB stores Rayleigh + ozone transmittance to space; alpha stores the Mie aerosol optical column
// separately so weather/rain density can vary dynamically without rebuilding this LUT.
layout(rgba16f) uniform writeonly image2D transOut;

void main() {
    ivec2 pixel_xy = ivec2(gl_GlobalInvocationID.xy);
    ivec2 lut_size = imageSize(transOut);
    if (any(greaterThanEqual(pixel_xy, lut_size))) return;

    vec2 lut_uv = vec2(pixel_xy) / vec2(lut_size - 1);
    float altitude_km = TOP * lut_uv.y * lut_uv.y;
    float max_horizon_km = sqrt(altitude_km * (2.0 * PLANET + altitude_km)) + sqrt(TOP * (2.0 * PLANET + TOP));
    float ray_length_km = mix(TOP - altitude_km, max_horizon_km, lut_uv.x);
    float radius_diff_sq = (TOP - altitude_km) * (2.0 * PLANET + TOP + altitude_km);
    float cos_zenith = (radius_diff_sq - ray_length_km * ray_length_km)
                       / max(0.000001, 2.0 * (PLANET + altitude_km) * ray_length_km);

    // 2-point Gauss-Legendre quadrature over 32 quadratic-spaced segments resolves both
    // the thin low-altitude aerosol layer and long grazing paths to the horizon.
    vec3 optical_column = vec3(0.0);
    float seg_start = 0.0;
    for (int step_idx = 1; step_idx <= 32; ++step_idx) {
        float step_fraction = float(step_idx) / 32.0;
        float seg_end = step_fraction * step_fraction * ray_length_km;
        vec2 gauss_dist = seg_start + (seg_end - seg_start) * vec2(0.211324865, 0.788675135);
        optical_column += 0.5 * (seg_end - seg_start)
                          * (profiles(altitude(altitude_km, cos_zenith, gauss_dist.x))
                             + profiles(altitude(altitude_km, cos_zenith, gauss_dist.y)));
        seg_start = seg_end;
    }

    imageStore(transOut, pixel_xy, vec4(exp(-airExtinction(optical_column, 0.0)), optical_column.y));
}
