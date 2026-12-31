uniform sampler2D lunarSurface;
uniform int moonPhase;
// The top square stores the projected near side. Smaller levels run
// left to right below it. Clamp each lookup within its own level.
vec4 sample_lunar_mip(vec2 uv, float level) {
    float side = 2048.0 * exp2(-level);
    vec2 origin = level == 0.0 ? vec2(0.0) : vec2(2048.0 - 2.0 * side, 2048.0);
    vec2 atlas_position = origin + clamp(uv * side, vec2(0.5), vec2(side - 0.5));
    return textureLod(lunarSurface, atlas_position / vec2(2048.0, 3072.0), 0.0);
}

vec3 lunar_disc(vec2 xy, int phase, float pixel) {
    float radius_squared = dot(xy, xy);
    if (radius_squared >= 1.0 + pixel) return vec3(0.0);
    vec2 uv = 0.5 + 0.5 * xy;
    float lod = clamp(log2(max(1.0, 1024.0 * pixel)) - 0.35, 0.0, 10.0);
    vec4 moon_sample = mix(sample_lunar_mip(uv, floor(lod)), sample_lunar_mip(uv, ceil(lod)), fract(lod));
    vec3 base = pow(moon_sample.rgb, vec3(2.2));
    float normal_dot_view = sqrt(max(0.0, 1.0 - radius_squared));
    float angle = float(phase) * 0.7853981634;
    float relief = (moon_sample.a - 128.0 / 255.0) * 0.8;
    float incident = normal_dot_view * cos(angle) - (xy.x + relief * normal_dot_view) * sin(angle);
    float light = max(0.0, incident);
    // A broad lunar backscatter lobe keeps the full moon bright at the
    // limb. Earthshine preserves a faint outline on the unlit side.
    float lunar_phase_light = 2.0 * light / max(0.05, normal_dot_view + light);
    float mask = 1.0 - smoothstep(1.0 - pixel, 1.0 + pixel, radius_squared);
    return base * vec3(1.0, 0.974, 0.92) * (0.016 + lunar_phase_light) * mask;
}
