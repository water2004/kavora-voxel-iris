#include "/lib/core/view.glsl"
#include "/lib/volume/noise_volume.glsl"
#include "/lib/core/noise.glsl"
#include "/lib/sky/satellite.glsl"
#include "/lib/post/lens.glsl"

// A sparse field of subpixel sources. Each pulse lives entirely inside a
// three-dimensional lattice cell, so there are no polar or longitude seams.
vec3 pinlights(vec3 view_direction, float footprint) {
    vec3 noise_position = view_direction * 139.0;
    vec4 seed = noise_corner_values(ivec3(floor(noise_position)), 512);
    float strength = smoothstep(0.921, 1.0, seed.x);
    if (strength <= 0.0) return vec3(0.0);
    vec3 offset = fract(noise_position) - 0.5 - 0.42 * (seed.yzw - 0.5);
    float size = 0.004 + 0.003 * strength * strength;
    float variance = size + min(0.011, footprint * footprint * 1720.0);
    float shape = (size / variance) * exp(-0.5 * dot(offset, offset) / variance);
    vec3 hue = mix(vec3(0.53, 0.66, 1.0), vec3(1.0, 0.78, 0.60), seed.y);
    return hue * (0.026 + 0.65 * strength * strength) * strength * shape
           * (1.0 - smoothstep(0.002, 0.009, footprint));
}

vec3 nebula(vec3 view_direction) {
    vec3 warp = sample_noise_volume(0.39 * view_direction + 0.64).xyz - 0.5;
    vec3 warped_direction = view_direction + 0.23 * warp;
    vec4 coarse_noise = sample_noise_volume(warped_direction * 0.77 + 0.34);
    vec4 fine_noise = sample_noise_volume(warped_direction * 3.1 + 0.17 * coarse_noise.xyz);
    float gas = dot(coarse_noise, vec4(0.47, 0.29, 0.17, 0.07));
    float filaments = dot(fine_noise, vec4(0.54, 0.26, 0.13, 0.07));
    float plane = dot(warped_direction, vec3(0.54, 0.64, -0.54)) + 0.23 * (coarse_noise.y - 0.5);
    float band = 0.23 + 0.77 * exp(-5.0 * plane * plane);
    float dust = smoothstep(0.12, 0.71, filaments * 0.4 + 0.6 * gas);
    float density = band * dust * dust * smoothstep(0.12, 0.56, gas);
    vec3 hue = mix(vec3(0.35, 0.19, 0.98), vec3(0.82, 0.325, 0.77), smoothstep(0.19, 0.72, coarse_noise.x));
    float haze = exp(-7.0 * abs(plane + 0.18));
    return vec3(0.00115, 0.00056, 0.0023) + 0.028 * density * hue
           + vec3(0.0036, 0.00168, 0.0092) * haze * (0.34 + 1.5 * filaments);
}

// Thin luminous disk with the zero-torque inner edge at r = 3. A
// circular emitter shifts by the projection of photon angular momentum
// on the disk pole. Keep a warm rim but moderate the blueshift in SDR.
vec4 stream(float inverse_radius, vec3 radial, float moment, float footprint) {
    if (inverse_radius <= 0.105 || inverse_radius >= 1.0 / 3.0) return vec4(0.0);
    float radius = 1.0 / inverse_radius;
    float flux = 476.0 * inverse_radius * inverse_radius * inverse_radius * (1.0 - sqrt(3.0 * inverse_radius));
    float fade = smoothstep(0.122, 0.183, inverse_radius) * (1.0 - smoothstep(0.323, 1.0 / 3.0, inverse_radius));
    float omega = sqrt(0.5 * inverse_radius * inverse_radius * inverse_radius);
    float shift = sqrt((1.0 - 1.5 * inverse_radius) / (1.0 - OBSERVER_U)) / max(0.4, 1.0 + omega * moment);
    float band = radius * 4.5;
    // The position on a circle is periodic, unlike a wrapped azimuth.
    vec3 noise_position = radial + vec3(0.21, 0.14, -0.42) * radius;
    float arms = lattice_value_noise(2.0 * noise_position, 64, true);
    float lanes = lattice_value_noise(vec3(band + arms, 0.0, 6.0 * arms), 256, false);
    float grain = lattice_value_noise(radial * 7.0 + radius * 14.0, 256, true);
    float signal = mix(0.065 + 1.78 * lanes, 0.98, smoothstep(0.003, 0.015, footprint));
    float temperature = shift * sqrt(sqrt(max(0.0, flux)));
    vec3 metal = mix(vec3(1.0, 0.123, 0.022), vec3(1.0, 0.73, 0.52), smoothstep(0.31, 0.86, temperature));
    metal = mix(metal, vec3(0.69, 0.78, 1.0), smoothstep(0.81, 1.17, temperature));
    float weight = flux * signal * pow(shift, 2.6);
    float opacity = fade * smoothstep(0.045, 0.74, grain * 0.65 + 0.72 * flux);
    return vec4(metal * (1.46 * weight + 0.005) * opacity, opacity);
}

vec3 end_sky(vec3 ray, float footprint, bool detail) {
    vec3 axis = world_sun_direction();
    vec3 up = vec3(-axis.y, axis.x, 0.0);
    float forward = dot(ray, axis);
    vec3 lateral = ray - axis * forward;
    float lateral_length = length(lateral);
    vec3 side = lateral_length < 0.00001 ? up : lateral / lateral_length;
    float alpha = atan(lateral_length, forward);
    vec3 pole = normalize(-up - vec3(0.0, 0.0, 0.29) + axis * 0.084);
    float crossing = atan(dot(pole, axis), dot(pole, side));
    float row = (crossing * float(ORBIT_ARC) / ORBIT_PI + 0.5) / float(ORBIT_ARC + 1);
    vec4 path = sample_orbit_path(vec2(orbit_column(alpha), row));
    float gap = alpha - CRITICAL_ANGLE;
    float jacobian = 1.0 + 0.148 / max(0.0001, gap);
    vec3 color = vec3(0.0);
    if (gap > 0.0 && dot(path.zw, path.zw) > 0.02) {
        vec3 view_direction = normalize(-axis * path.z + side * path.w);
        float stable = smoothstep(0.25, 3.0, gap / max(0.0001, footprint));
        color = mix(vec3(0.00063, 0.0003, 0.0021), nebula(view_direction), stable);
        if (detail) color += pinlights(view_direction, jacobian * footprint) * stable;
    }
    if (alpha < 0.91) {
        vec3 line = -axis * cos(crossing) + side * sin(crossing);
        float moment = dot(cross(-axis, side), pole) * lateral_length / ORBIT_FACTOR;
        vec4 front = stream(path.x, line, moment, footprint);
        vec4 back = stream(path.y, -line, moment, footprint);
        color = back.rgb + (1.0 - back.a) * color;
        color = front.rgb + (1.0 - front.a) * color;
        // The unresolved higher-order images collapse towards a thin
        // annulus. Preserve its angular integral as pixel size changes.
        float spread = sqrt(0.0012 * 0.0012 + 0.23 * footprint * footprint);
        float radius = gap / spread;
        color += vec3(0.62, 0.73, 1.4) * (0.0012 / spread) * exp(-0.5 * radius * radius);
        float halo = dot(side, up);
        float glow = exp(-26.0 * abs(gap)) + 0.245 * exp(-6.0 * abs(gap))
                     + 0.094 * exp(-52.0 * (gap - 0.22) * (gap - 0.22)) * (0.58 + 0.42 * halo);
        color += vec3(0.16, 0.147, 0.231) * glow * (1.0 - smoothstep(0.37, 0.91, alpha));
    }
    return satellite(ray, axis, footprint, color);
}
