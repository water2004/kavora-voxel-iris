uniform sampler2D lunarSurface;
uniform int moonPhase;
// The top square stores the projected near side. Smaller levels run
// left to right below it. Clamp each lookup within its own level.
vec4 lunarLevel(vec2 uv, float level) {
    float side = 2048.*exp2(-level);
    vec2 origin = level == 0. ? vec2(0.) : vec2(2048.-2.*side, 2048.);
    vec2 p = origin+clamp(uv*side, vec2(.5), vec2(side-.5));
    return textureLod(lunarSurface, p/vec2(2048., 3072.), 0.);
}

vec3 lunarDisc(vec2 xy, int phase, float pixel) {
    float r2 = dot(xy, xy);
    if (r2 >= 1.+pixel) return vec3(0.);
    vec2 uv = .5+.5*xy;
    float lod = clamp(log2(max(1., 1024.*pixel))-.35, 0., 10.);
    vec4 sampleMoon = mix(lunarLevel(uv, floor(lod)), lunarLevel(uv, ceil(lod)), fract(lod));
    vec3 base = pow(sampleMoon.rgb, vec3(2.2));
    float mu = sqrt(max(0., 1.-r2));
    float angle = float(phase)*.7853981634;
    float relief = (sampleMoon.a-128./255.)*.8;
    float incident = mu*cos(angle)-(xy.x+relief*mu)*sin(angle);
    float light = max(0., incident);
    // A broad lunar backscatter lobe keeps the full moon bright at the
    // limb. Earthshine preserves a faint outline on the unlit side.
    float phaseLight = 2.*light/max(.05, mu+light);
    float mask = 1.-smoothstep(1.-pixel, 1.+pixel, r2);
    return base*vec3(1., .974, .92)*(.016+phaseLight)*mask;
}
