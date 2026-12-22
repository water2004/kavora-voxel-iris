#if KV_TONE_MAPPER == 1
// Analytic AgX SDR view with an inset/outset gamut pair that attenuates
// intense reds smoothly toward orange-gold rather than salmon pink, while
// preserving exact neutral white/grey invariance.
vec3 agxBase(vec3 x) {
    const mat3 inputGamut = mat3(
        .865, .095, .030,
        .075, .855, .065,
        .060, .050, .905);
    const mat3 displayGamut = mat3(
        1.16923369, -.12818665, -.02955235,
       -.09707891, 1.18516692, -.08190440,
       -.07215478, -.05698027, 1.11145675);
    vec3 rgb = inputGamut*x;
    // Evaluate Smith's sigmoid in stops from middle grey. The two
    // scales place black at -10 EV and the white endpoint at +6.5 EV.
    vec3 ev = clamp(log2(max(rgb, vec3(.18/1024.))/.18), -10., 6.5);
    vec3 offset = ev*(2.4/16.5);
    vec3 k = mix(vec3(2.35043813), vec3(1.65333288), greaterThan(ev, vec3(0.)));
    vec3 a = abs(offset);
    vec3 encoded = .48943709+offset*pow(1.+k*a*sqrt(a), vec3(-2./3.));
    vec3 linear = pow(clamp(encoded, 0., 1.), vec3(2.4));

    vec3 display = clamp(displayGamut*linear, 0., 1.);
    display = clamp(mix(vec3(luminance(display)), display, 1.12), 0., 1.);
    return mix(display*12.92, 1.055*pow(display, vec3(1./2.4))-.055,
               greaterThan(display, vec3(.0031308)));
}
#endif

vec3 film(vec3 color) {
#if KV_TONE_MAPPER == 1
    return pow(agxBase(max(color, vec3(0.))), vec3(1./KV_GAMMA));
#else
    // Keep the shoulder asymptotic. Deep saturated emitters would shift to
    // white prematurely if compressed into a small gamut before the curve.
    vec3 x = max(color, vec3(0.));
    float y = luminance(x);
    x = mix(x, vec3(y), mix(.018, .005, smoothstep(.085, .54, y)));
    float power = mix(.708, .823, smoothstep(.002, .055, y))/KV_GAMMA;
    return pow(x/(x+.22), vec3(power));
#endif
}
