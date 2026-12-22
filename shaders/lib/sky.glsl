#ifdef KV_END
#include "/lib/void.glsl"
#else
#include "/lib/galaxy.glsl"
#endif
#ifdef KV_OVERWORLD
#include "/lib/moon.glsl"
#include "/lib/aurora.glsl"
vec3 solarDisc() {
    return (56./AIR_PI)*airLight(0)*(1.-rainStrength);
}
vec3 skyDiscs(vec3 d, vec3 sun) {
    float c = dot(d, sun);
    if (abs(c)<.9985) return vec3(0.);
    vec3 t = normalize(cross(sun, abs(sun.z)<.98?vec3(0, 0, 1):vec3(1, 0, 0)));
    vec2 q = vec2(dot(t, d), dot(cross(sun, t), d));
    float mask = 1.-smoothstep(.025, .028, max(abs(q.x), abs(q.y)));
    float pixel = 2.*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
    vec3 moon = airLight(1)/vec3(.157, .244, .322)*(1.-rainStrength);
    float limit = tangentMu(airHeight());
    return (c>0.?solarDisc()*mask:moon*lunarDisc(q/.033, moonPhase, pixel/.033))*smoothstep(limit-.004, limit+.004, d.y);
}
#endif
vec3 skyRadiance(vec3 d) {
#ifdef KV_OVERWORLD
    vec3 solar = sunDir();
    vec3 c = skyAir(d, solar, rainStrength);
    c += skyDiscs(d, solar);
    float amount = stellarVisibility(d);
    if (amount>0.) {
        vec3 g = galacticDirection(d);
        float pixelAngle = 2.*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
        c += (milkyWay(g, pixelAngle)+KV_STARS*foregroundStars(g, pixelAngle))*amount;
    }
    c += auroraRadiance(d);
    return c;
#elif defined(KV_END)
    float pixelAngle = 2.*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
    vec3 centre, north;
    planetFrame(centre, north);
    bool limb = abs(dot(d, centre)-sqrt(1.-RADIUS*RADIUS))<.005;
    bool critical = abs(dot(d, sunDir())-cos(CRITICAL_ANGLE))<.0015;
    bool edgeOn = abs(dot(d, north))<.026 && abs(dot(centre, north))<.07;
    if (!(limb || critical || edgeOn)) return voidSky(d, pixelAngle, true);
    vec3 c = vec3(0.);
    for (int i = 0; i<4; i++) {
        vec2 stepUv = vec2(i&1, i>>1)*2.-1.;
        vec3 ray = worldRay((gl_FragCoord.xy+.273*stepUv)*pixelSize());
        c += voidSky(ray, pixelAngle, true);
    }
    return c*.25;
#else
    return fogColor*fogColor*.42;
#endif
}
