#include "/lib/water/wave_strength.glsl"
#include "/lib/water/ripple.glsl"
// Project the pixel onto the horizontal wave field. Filter more strongly
// along the long direction, retaining cross-wave detail at grazing angles.
vec4 filtered_band(sampler2D field, vec2 coord, vec2 axis, vec2 footprint, WaveBand band,
                   out float retained) {
    float period = band.period;
    float peak = band.peak_wavelength;
    vec2 uv = coord / period;
    vec4 center = textureLod(field, fract(uv), 0.0);
    float filter_width = footprint.x / peak;
    retained = exp(-1.3 * filter_width * filter_width - 4.0 * pow(footprint.y / peak, 2.0));
    float footprint_texels = footprint.x * float(wave_resolution) / period;
    if (footprint_texels > 1.0 && retained > 0.002) {
        vec2 offset = axis * (0.31 * min(footprint.x, peak * 0.71) / period);
        vec4 sides = textureLod(field, fract(uv + offset), 0.0) + textureLod(field, fract(uv - offset), 0.0);
        center += (sides - 2.0 * center) * (0.28 * smoothstep(1.0, 3.0, footprint_texels));
    }
    return center * retained;
}

vec3 water_wave_normal(vec3 surface_position, vec3 view_ray, float distance_to_eye, float sky_access,
                       vec3 geometric_normal, out float slope_deviation, out float disturbance) {
    vec2 world_xz = cameraPosition.xz + surface_position.xz;
    float minor_axis_width = render_pixel_span(distance_to_eye);
    vec2 footprint = vec2(minor_axis_width / max(0.012, abs(dot(geometric_normal, view_ray))), minor_axis_width);
    vec2 axis = normalize(view_ray.xz + vec2(0.000001));
    float swell_retention, chop_retention;
    vec4 swell_sample = filtered_band(swellTex, world_xz, axis, footprint, swell_band, swell_retention);
    vec4 chop_sample = filtered_band(chopTex, world_xz, axis, footprint, chop_band, chop_retention);
    float wind = surface_wind(world_xz, sky_access);
    vec4 wave = (KV_SWELL * swell_sample + KV_CHOP * chop_sample) * wind;
    vec2 slope = wave.zw;
    vec2 rain_slope = ripple_patch(eye_in_grid() + surface_position, footprint.x, false)[2].xz * sky_access;
    slope += rain_slope;
    disturbance = ripple_sheen(rain_slope, view_ray.xz);
    vec3 wave_normal = normalize(geometric_normal - vec3(slope.x, 0.0, slope.y));
    slope_deviation = 0.004
                      + wind * 0.031
                            * sqrt(max(0.0, KV_SWELL * KV_SWELL * (1.0 - swell_retention * swell_retention)
                                                + KV_CHOP * KV_CHOP * (1.0 - chop_retention * chop_retention)));
    return wave_normal;
}
