// Log luminance is averaged independently of the bloom threshold. The
// guide is scene-linear and never includes the previous frame's exposure.
float logLight(vec3 rgb) {
    return log2(max(luminance(rgb), 1e-5));
}

// Interpolate normal and short exposures in stops. Keep fine contrast by
// applying most of the correction to the local base. Gate each level
// against the centre so a bright window cannot darken its frame.
float localExposure(vec4 pyramid, float ev, float amount) {
    vec4 stops = pyramid+ev-log2(0.18);
    vec4 bias = -2.5*smoothstep(1.25, 6.75, stops);
    vec3 distanceEV = abs(stops.yzw-stops.xxx);
    vec3 support = vec3(0.35, 0.26, 0.19)*(1.0-smoothstep(0.45, 2.0, distanceEV));
    return exp2(amount*(bias.x+dot(support, bias.yzw-bias.xxx)));
}

vec3 bloomFlux(vec3 x) {
    float y = max(0.0, luminance(x));
    return x*(y/(y+0.155));
}
