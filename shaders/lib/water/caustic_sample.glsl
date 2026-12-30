#include "/lib/core/cell.glsl"
#include "/lib/water/caustic_projection.glsl"

// Both the bed and suspended particles follow the same bent ray up to the
// surface. Convert from voxel coordinates before adding the world origin.
vec2 water_entry_xz(vec3 receiver_in_grid, vec3 to_surface, float water_distance) {
    return cameraPosition.xz + ((receiver_in_grid - eye_in_grid()) + water_distance * to_surface).xz;
}

vec2 entry_swell_slope(vec2 entry_xz) {
    const float swell_period = 64.0;
    return textureLod(swellTex, fract(entry_xz / swell_period), 0.0).zw;
}

vec2 sample_caustic_volume(vec3 uvw) {
    vec3 texel_position = vec3(fract(uvw.xy) * float(caustic_resolution), uvw.z * float(caustic_layers)) - 0.5;
    ivec3 base_texel = ivec3(floor(texel_position));
    vec3 fraction = fract(texel_position);
    vec2 gain = vec2(0.0);
    // Trilinear interpolation visits the eight corners of one cell.
    for (int corner = 0; corner < 8; corner++) {
        ivec3 offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
        vec3 axis_weights = mix(1.0 - fraction, fraction, vec3(offset));
        ivec3 texel = base_texel + offset;
        texel.z = clamp(texel.z, 0, caustic_layers - 1);
        gain += axis_weights.x * axis_weights.y * axis_weights.z * filtered_caustic(caustic_index(texel));
    }
    return gain;
}

float caustic_strength(float sun_height, float vertical_depth) {
    float visible = smoothstep(0.075, 0.44, sun_height) * (1.0 - 0.58 * rainStrength);
    visible *= 1.0 - smoothstep(28.0, 49.0, vertical_depth);
    return KV_CAUSTICS * visible;
}

// Swell displaces the entry point over its own longer period. The shorter
// chop band supplies the focused light, scaled to the local wind strength.
vec2 caustic_gain(vec2 entry_xz, vec2 swell_slope, vec3 to_light, vec3 to_surface,
                   float vertical_depth, float strength) {
    float wind = waveStrength(entry_xz);
    vec2 tilt = swell_slope * wind * KV_SWELL;
    vec2 chop_origin = entry_xz - vertical_depth * caustic_deflection(tilt, to_light, to_surface);
    float depth_in_layers = vertical_depth * wind * KV_CHOP / (caustic_layer_spacing * caustic_reference_wind);
    float layer_center = clamp(depth_in_layers - 0.5, 0.5, float(caustic_layers) - 0.5);
    vec2 gain = sample_caustic_volume(vec3(chop_origin / caustic_period, layer_center / float(caustic_layers)));
    return max(vec2(0.0), mix(vec2(1.0), gain, strength * min(1.0, depth_in_layers)));
}

// On the bed, skip the swell lookup when the caustic is not visible.
// In the water column the broad shafts need that same lookup regardless.
vec2 bed_caustic_gain(vec3 receiver_in_grid, vec3 to_light, vec3 to_surface, float water_distance) {
    if (water_distance <= 0.0) return vec2(1.0);
    float vertical_depth = water_distance * to_surface.y;
    float strength = caustic_strength(to_light.y, vertical_depth);
    if (strength == 0.0) return vec2(1.0);
    vec2 entry_xz = water_entry_xz(receiver_in_grid, to_surface, water_distance);
    return caustic_gain(entry_xz, entry_swell_slope(entry_xz), to_light, to_surface, vertical_depth, strength);
}
