#include "/lib/core/bindings.glsl"

// The clear and filter dispatches cover one texel per invocation. Keep
// their workGroups and the two volumes in shaders.properties in sync.
const int caustic_resolution = 128;
const int caustic_layers = 8;

// Trace a 2x2 grid of incident rays per texel. Each ray carries exactly
// one packet of fixed-point energy, even after bilinear deposition.
const int rays_per_texel_axis = 2;
const int caustic_ray_resolution = caustic_resolution * rays_per_texel_axis;
const float packet_energy = 4096.0;
const float uniform_texel_energy = float(rays_per_texel_axis * rays_per_texel_axis) * packet_energy;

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

// Both gains follow the same parcel of water. Comparing them here
// separates changing illumination from a moving eye or jittered receiver.
vec2 filtered_caustic(int index) {
    return unpackHalf2x16(caustic_data[caustic_texel_count + index]);
}

void store_filtered_caustic(int index, float gain) {
    float previous_gain = filtered_caustic(index).x;
    // The first dispatch can see uninitialized storage.
    if (!(previous_gain >= 0.0 && previous_gain <= 65504.0)) previous_gain = gain;
    caustic_data[caustic_texel_count + index] = packHalf2x16(vec2(gain, previous_gain));
}
