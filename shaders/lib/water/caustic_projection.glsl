#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/water/medium.glsl"
#include "/lib/water/wave_strength.glsl"
#include "/lib/water/caustic.glsl"

// Trace and lookup share one horizontal chop period. The first receiving
// plane is one layer spacing below the surface.
const float caustic_period = chop_band.period;
const float caustic_texels_per_block = float(caustic_resolution) / caustic_period;
const float caustic_layer_spacing = 4.0;
const float caustic_reference_wind = 0.56;

// Displacement per block of vertical depth relative to a flat interface.
// The traced wave ray travels down, while to_surface points up toward the sun.
vec2 caustic_deflection(vec2 slope, vec3 to_light, vec3 to_surface) {
    vec3 wave_normal = normalize(vec3(-slope.x, 1.0, -slope.y));
    vec3 wave_ray = refract(-to_light, wave_normal, WATER_ETA);
    return wave_ray.xz / max(0.25, -wave_ray.y) + to_surface.xz / to_surface.y;
}
