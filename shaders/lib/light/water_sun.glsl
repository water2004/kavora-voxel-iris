#include "/lib/water/medium.glsl"
#include "/lib/light/water_exit.glsl"

// The shadow atlas accumulates extinction along the straight air beam.
// Query it at the interface. Only the bent segment below it absorbs water.
vec3 waterSunlight(vec3 sample_position, vec3 light_direction, vec3 refracted_direction,
                   out float water_distance) {
    vec3 tint, extinction;
    water_distance = beamLength(sample_position, refracted_direction, length(vec3(extent)), tint, extinction);
    if (water_distance < 0.0) return vec3(0.0);
    vec3 surface_position = sample_position + refracted_direction * (water_distance + 0.012);
    vec3 transmission = shadowAt(surface_position - eyePoint(), light_direction, 1);
    if (light_direction.y > 0.04) transmission *= cloudShadow(surface_position - eyePoint());
    return tint * transmission * waterBeamThrough(light_direction, refracted_direction, water_distance, extinction);
}
