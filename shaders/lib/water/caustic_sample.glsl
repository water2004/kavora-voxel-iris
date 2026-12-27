#include "/lib/water/caustic.glsl"
#include "/lib/water/wave_strength.glsl"
float focusAt(vec3 uv) {
    vec3 texel_position = vec3(fract(uv.xy) * 128.0, uv.z * 8.0) - 0.5;
    ivec3 base_cell = ivec3(floor(texel_position));
    vec3 cell_fraction = fract(texel_position);
    float sum = 0.0;
    for (int corner_index = 0; corner_index < 8; corner_index++) {
        ivec3 offset = (ivec3(corner_index) >> ivec3(0, 1, 2)) & 1;
        vec3 axis_weights = mix(1.0 - cell_fraction, cell_fraction, vec3(offset));
        ivec3 cell = base_cell + offset;
        cell.z = clamp(cell.z, 0, 7);
        sum += axis_weights.x * axis_weights.y * axis_weights.z * filteredFocus(focusIndex(cell));
    }
    return sum;
}

float causticGain(vec3 sample_position, vec3 light, vec3 bent, float path) {
    if (path <= 0.0) return 1.0;
    float depth = path * bent.y;
    float visible = smoothstep(0.075, 0.44, light.y) * (1.0 - 0.58 * rainStrength);
    visible *= 1.0 - smoothstep(28.0, 49.0, depth);
    if (KV_CAUSTICS * visible == 0.0) return 1.0;
    vec2 entry_xz = cameraPosition.xz + ((sample_position - eye_in_grid()) + path * bent).xz;
    float wind = waveStrength(entry_xz);
    // The swell changes the entry point over a longer period. Apply its
    // displacement to the short band without tiling it four times as fast.
    vec2 tilt = textureLod(swellTex, fract(entry_xz / 64.0), 0.0).zw * wind * KV_SWELL;
    vec2 origin = entry_xz - depth * deflection(tilt, light, bent);
    float plane = depth * wind * KV_CHOP / (FOCUS_DEPTH * FOCUS_WIND);
    vec3 uv = vec3(origin / 16.0, clamp(plane - 0.5, 0.5, 7.5) / 8.0);
    float gain = focusAt(uv);
    return max(0.0, mix(1.0, gain, KV_CAUSTICS * visible * min(1.0, plane)));
}
