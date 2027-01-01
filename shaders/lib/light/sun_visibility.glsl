#include "/lib/light/daylight.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/light/beam_occlusion.glsl"
#include "/lib/water/caustic_sample.glsl"

struct SolarVisibility {
    vec3 transmission;
    float canopy;
    bool submerged;
    float caustic_change; // fractional change in focused sunlight
};

// Colortex22 carries the result from camera visibility to surface lighting.
// A submerged receiver has no canopy term. Its signed caustic delta
// occupies [-3,-1], leaving zero and positive values for dry surfaces.
vec4 pack_solar_visibility(SolarVisibility visibility) {
    float tag = visibility.submerged ? visibility.caustic_change - 2.0 : visibility.canopy;
    return vec4(visibility.transmission, tag);
}

SolarVisibility unpack_solar_visibility(vec4 beam) {
    bool submerged = beam.a < 0.0;
    return SolarVisibility(beam.rgb, max(0.0, beam.a), submerged, submerged ? beam.a + 2.0 : 0.0);
}

// Refracted sunlight enters at the water surface. Outside the voxel
// window the vertical water depth supplies the flat-interface path.
vec3 submerged_transmission(vec3 camera_relative_position, vec3 face_normal, vec3 light_direction,
                            vec3 underwater_direction, WaterColumn water, out float change) {
    change = 0.0;
    float flat_distance = water.depth / underwater_direction.y;
    float water_distance = flat_distance;
    vec3 receiver_in_grid = camera_to_grid(camera_relative_position) + 0.025 * face_normal;
    float detail_weight = 1.0 - smoothstep(37.0, 53.0, length(camera_relative_position.xz));
    vec3 transmission = vec3(0.0);
    if (detail_weight > 0.0 && in_voxel_window(ivec3(floor(receiver_in_grid)))) {
        WaterExit path;
        transmission = trace_sun_through_water(receiver_in_grid, light_direction, underwater_direction, path);
        // A ray stopped by terrain is a valid shadow. Only a missing
        // interface needs the flat-water approximation.
        if (path.distance > 0.0) water_distance = mix(water_distance, path.distance, detail_weight);
        else if (!path.blocked) detail_weight = 0.0;
    } else {
        detail_weight = 0.0;
    }
    // A valid near hit already sampled both shadow maps at the interface.
    if (detail_weight < 1.0) {
        vec3 entry = camera_relative_position + underwater_direction * flat_distance;
        vec3 flat_beam = solar_visibility(entry, light_direction, water.sky_access) * cloud_shadow(entry)
                         * water_beam_transmission(light_direction, underwater_direction,
                                                   flat_distance, water.extinction);
        transmission = mix(flat_beam, transmission, detail_weight);
    }
    float footprint = render_pixel_span(length(camera_relative_position));
    if (footprint < 0.35) {
        vec2 gain = bed_caustic_gain(receiver_in_grid, light_direction, underwater_direction, water_distance);
        gain = mix(gain, vec2(1.0), smoothstep(0.08, 0.35, footprint));
        // Carry the brighter beam and a signed relative delta. The ratio
        // stays bounded even when the current caustic vanishes entirely.
        float peak_gain = max(gain.x, gain.y);
        transmission *= peak_gain;
        change = peak_gain > 0.0 ? (gain.x - gain.y) / peak_gain : 0.0;
    }
    return transmission;
}

// Visibility belongs to the geometric surface. The BRDF and leaf response
// are evaluated later, with the original detailed normal.
SolarVisibility trace_sunlight(vec3 position, vec3 face, int material_id, float height_visibility,
                                    float sky_access, WaterColumn water, int shadow_samples) {
    vec3 light_direction = key_light_direction();
    if (water.depth > 0.0) {
        vec3 underwater_direction = refracted_sun_direction(light_direction);
        float change;
        vec3 transmission = submerged_transmission(position, face, light_direction, underwater_direction, water, change);
        return SolarVisibility(transmission, 0.0, true, change);
    }
    bool leaves = is_foliage(material_id);
    if (!leaves && dot(face, light_direction) <= 0.0) return SolarVisibility(vec3(0.0), 0.0, false, 0.0);
    if (material_id == MAT_HAND) {
        float beam = height_visibility * smoothstep(0.0, 0.64, sky_access);
        return SolarVisibility(vec3(beam), 0.0, false, 0.0);
    }
    SunShadow shadow = sample_sun_shadow(position, leaves ? light_direction : face, shadow_samples);
    vec3 transmission = solar_visibility(shadow, position, sky_access);
    if (!leaves)
        transmission = resolve_beam(transmission, position + face * 0.002, light_direction, sky_access, shadow.texel_span);
    float incident = height_visibility * cloud_shadow(position);
    return SolarVisibility(incident * transmission,
                           incident * shadow.coverage * shadow.canopy, false, 0.0);
}
