#include "/lib/core/view.glsl"
#include "/lib/core/bindings.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/water/medium.glsl"

// One 16-block chop period spans 128 texels on each horizontal plane.
// Plane zero receives light four blocks below the surface. Keep the Iris
// workGroups literals and the two volumes in shaders.properties in sync.
const int caustic_resolution = 128;
const int caustic_layers = 8;
const float caustic_period = 16.0;
const float caustic_texels_per_block = float(caustic_resolution) / caustic_period;
const float caustic_layer_spacing = 4.0;
const float caustic_reference_wind = 0.56;

// Trace a 2x2 grid of incident rays per texel. Each ray carries exactly
// one packet of fixed-point energy, even after bilinear deposition.
const int rays_per_texel_axis = 2;
const int caustic_ray_resolution = caustic_resolution * rays_per_texel_axis;
const float packet_energy = 4096.0;
const float uniform_texel_energy = float(rays_per_texel_axis * rays_per_texel_axis) * packet_energy;

// Displacement per block of vertical depth relative to a flat interface.
// The traced wave ray travels down, while to_surface points up toward the sun.
vec2 caustic_deflection(vec2 slope, vec3 to_light, vec3 to_surface) {
    vec3 wave_normal = normalize(vec3(-slope.x, 1.0, -slope.y));
    vec3 wave_ray = refract(-to_light, wave_normal, WATER_ETA);
    return wave_ray.xz / max(0.25, -wave_ray.y) + to_surface.xz / to_surface.y;
}

// Integer deposition and filtered float gains occupy consecutive volumes.
// XY wrap over the periodic patch. Z is a depth layer and never wraps.
const int caustic_texel_count = caustic_resolution * caustic_resolution * caustic_layers;
layout(std430, binding = KV_BIND_WATER_FOCUS) buffer WaterFocus {
    uint caustic_data[];
};

int caustic_index(ivec3 texel) {
    ivec2 wrapped = texel.xy & (caustic_resolution - 1);
    return wrapped.x + caustic_resolution * (wrapped.y + caustic_resolution * texel.z);
}

float filtered_caustic(int index) {
    return uintBitsToFloat(caustic_data[caustic_texel_count + index]);
}

void store_filtered_caustic(int index, float gain) {
    caustic_data[caustic_texel_count + index] = floatBitsToUint(gain);
}
