vec3 film(vec3 color) {
    // Keep the shoulder asymptotic. Deep saturated emitters would shift to
    // white prematurely if compressed into a small gamut before the curve.
    vec3 x = max(color,vec3(0.));
    float y = luminance(x);
    x = mix(x,vec3(y),mix(.063,.009,smoothstep(.085,.54,y)));
    float power = mix(.708,.823,smoothstep(.002,.055,y))/KV_GAMMA;
    return pow(x/(x+.22),vec3(power));
}
