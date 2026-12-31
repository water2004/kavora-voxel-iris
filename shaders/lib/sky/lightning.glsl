#ifndef KV_LIGHTNING_FIELD
#define KV_LIGHTNING_FIELD
#include "/lib/cloud/state.glsl"

// The shape and the lighting share the same world-space channel.
// Coarse offsets kink the discharge without moving either attachment.
const vec3 arc_color = vec3(0.62, 0.74, 1.0);

float discharge_seed() { return discharge_state.x; }
bool is_ground_strike() { return discharge_state.y > 0.5; }
float flash_intensity() { return discharge_origin.w; }
float previous_flash_intensity() { return discharge_state.z; }

bool flash_active() {
    return is_overworld && KV_LIGHTNING > 0.0 && flash_intensity() > 0.0;
}

float flash_change() {
    return is_overworld ? abs(flash_intensity() - previous_flash_intensity()) : 0.0;
}

vec3 flash_knee() {
    vec3 offset = fract(discharge_seed() * vec3(81.7, 63.3, 112.5)) - 0.5;
    float length_scale = length(discharge_origin.xyz - discharge_target.xyz);
    vec3 knee = mix(discharge_origin.xyz, discharge_target.xyz, 0.50) + offset * (length_scale * vec3(0.23, 0.13, 0.23));
    // A sheet discharge can arc out below the ceiling between cells.
    if (!is_ground_strike()) knee.y -= min(175.0, 0.18 * length_scale);
    return knee;
}

vec3 channel_delta(vec3 point, vec3 start, vec3 end) {
    vec3 line = end - start;
    float fraction = saturate(dot(point - start, line) / max(0.01, dot(line, line)));
    return start + fraction * line - point;
}

// A narrow core and a broad shoulder approximate light diffusing out
// through a wet cloud. The camera march handles extinction to the eye.
float scattered_flash(float distance_squared) {
    float core = 1.0 / (1.0 + distance_squared * (1.0 / (67.0 * 67.0)));
    float scatter = 1.0 / (1.0 + distance_squared * (1.0 / (327.0 * 327.0)));
    return flash_intensity() * (5.8 * core + 0.43 * scatter * scatter);
}

float cloud_discharge_light(vec3 relative_point) {
    vec3 knee = flash_knee();
    vec3 upper = channel_delta(relative_point, discharge_origin.xyz, knee);
    vec3 lower = channel_delta(relative_point, knee, discharge_target.xyz);
    return scattered_flash(min(dot(upper, upper), dot(lower, lower)));
}

// The diffuse part of a sheet flash comes from above. At ground contact,
// use the lower few metres of the channel as a broad, local emitter.
vec3 storm_irradiance(vec3 position, float sky_access, out vec3 to_light) {
    vec3 source = is_ground_strike() ? discharge_target.xyz + vec3(0.0, 6.5, 0.0)
                                     : mix(discharge_origin.xyz, discharge_target.xyz, 0.5);
    vec3 delta = source - position;
    float distance_squared = max(0.01, dot(delta, delta));
    to_light = delta * inversesqrt(distance_squared);
    float open = smoothstep(0.10, 0.94, sky_access);
    float sky = 0.072 / (1.0 + dot(delta.xz, delta.xz) / 2500000.0);
    float local = 0.0;
    if (is_ground_strike()) {
        local = 7.5 / (1.0 + 0.019 * distance_squared);
        local *= 1.0 - smoothstep(42.0, 95.0, sqrt(distance_squared));
    }
    return arc_color * (flash_intensity() * (sky + local) * open);
}

// Environment rows normally refresh over four frames. Keep transient
// light out of that history and add it only when reading the sky.
vec3 storm_sky(vec3 direction, float cloud_opacity) {
    if (!flash_active()) return vec3(0.0);
    // Project just the portion inside the cloud onto the sky. The
    // lower channel is often near the eye, where its radius would
    // otherwise light every ray at the horizon, including reflections.
    vec3 start = discharge_origin.xyz;
    vec3 end = is_ground_strike() ? mix(start, discharge_target.xyz, 0.14) : discharge_target.xyz;
    vec3 midpoint = mix(start, end, 0.5);
    float along = max(0.0, dot(midpoint, direction));
    vec3 to_cloud = channel_delta(direction * along, start, end);
    float scattering = scattered_flash(dot(to_cloud, to_cloud));
    float above = smoothstep(-0.07, 0.19, direction.y);
    return arc_color * above * (0.012 * flash_intensity() + (0.022 + 0.29 * cloud_opacity) * scattering);
}
#endif
