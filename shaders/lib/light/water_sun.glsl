#include "/lib/water/medium.glsl"
#include "/lib/light/water_exit.glsl"

// The shadow atlas accumulates extinction along the straight air beam.
// Query it at the interface. Only the bent segment below it absorbs water.
vec3 waterSunlight(vec3 sample_position, vec3 air, vec3 bent, vec3 sigma, out float path) {
    vec3 tint;
    path = beamLength(sample_position, bent, length(vec3(extent)), tint);
    if (path < 0.0) return vec3(0.0);
    vec3 surface_position = sample_position + bent * (path + 0.012);
    vec3 trans = shadowAt(surface_position - eyePoint(), air, 1);
    if (air.y > 0.04) trans *= cloudShadow(surface_position - eyePoint());
    return tint * trans * waterBeamThrough(air, bent, path, sigma);
}
