#if KV_TONE_MAPPER == 1
// Analytic approximation of the AgX SDR view (Sobotka / Chow).
// BT.709 to inset BT.2020, and outset BT.2020 back to BT.709, with
// each pair of linear transforms composed ahead of time.
vec3 agxBase(vec3 x) {
    const mat3 inputGamut=mat3(
        .54481475, .14041695, .08881042,
        .37378740, .75413755, .17887176,
        .08139785, .10544550, .73231782);
    const mat3 displayGamut=mat3(
        1.96488741,-.29931336,-.16435274,
       -.85598850, 1.32639796,-.23818397,
       -.10889891,-.02708460, 1.40253671);
    vec3 rgb=inputGamut*x;
    // Evaluate Smith's sigmoid in stops from middle grey. The two
    // scales place black at -10 EV and the white endpoint at +6.5 EV.
    vec3 ev=clamp(log2(max(rgb,vec3(.18/1024.))/.18),-10.,6.5);
    vec3 offset=ev*(2.4/16.5);
    vec3 k=mix(vec3(2.35043813),vec3(1.65333288),greaterThan(ev,vec3(0.)));
    vec3 a=abs(offset);
    vec3 encoded=.48943709+offset*pow(1.+k*a*sqrt(a),vec3(-2./3.));
    vec3 linear=pow(clamp(encoded,0.,1.),vec3(2.4));

    // A monotone curve preserves channel order. Interpolate the hue
    // within that sector, keeping the new brightness and chroma range.
    float low=min(rgb.r,min(rgb.g,rgb.b));
    float high=max(rgb.r,max(rgb.g,rgb.b));
    float black=min(linear.r,min(linear.g,linear.b));
    float white=max(linear.r,max(linear.g,linear.b));
    vec3 hue=(rgb-low)/max(high-low,1e-10);
    vec3 formed=mix(black+(white-black)*hue,linear,.4);

    vec3 display=clamp(displayGamut*formed,0.,1.);
    return mix(display*12.92,1.055*pow(display,vec3(1./2.4))-.055,
               greaterThan(display,vec3(.0031308)));
}
#endif

vec3 film(vec3 color) {
#if KV_TONE_MAPPER == 1
    return pow(agxBase(max(color,vec3(0.))),vec3(1./KV_GAMMA));
#else
    // Keep the shoulder asymptotic. Deep saturated emitters would shift to
    // white prematurely if compressed into a small gamut before the curve.
    vec3 x = max(color,vec3(0.));
    float y = luminance(x);
    x = mix(x,vec3(y),mix(.018,.005,smoothstep(.085,.54,y)));
    float power = mix(.708,.823,smoothstep(.002,.055,y))/KV_GAMMA;
    return pow(x/(x+.22),vec3(power));
#endif
}
