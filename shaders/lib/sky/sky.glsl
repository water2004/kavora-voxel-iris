#ifdef KV_END
#include "/lib/sky/void.glsl"
#else
#include "/lib/sky/galaxy.glsl"
#endif
#ifdef KV_OVERWORLD
#include "/lib/sky/moon.glsl"
#include "/lib/sky/aurora.glsl"
vec3 solarDisc() {
    return (56.0/AIR_PI)*airLight(0)*(1.0-rainStrength);
}
vec3 skyDiscs(vec3 d, vec3 sun) {
    float c = dot(d, sun);
    if (abs(c)<0.9985) return vec3(0.0);
    vec3 t = normalize(cross(sun, abs(sun.z)<0.98?vec3(0, 0, 1):vec3(1, 0, 0)));
    vec2 q = vec2(dot(t, d), dot(cross(sun, t), d));
    float mask = 1.0-smoothstep(0.025, 0.028, max(abs(q.x), abs(q.y)));
    float pixel = 2.0*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
    vec3 moon = airLight(1)/vec3(0.157, 0.244, 0.322)*(1.0-rainStrength);
    float limit = tangentMu(airHeight());
    return (c>0.0?solarDisc()*mask:moon*lunarDisc(q/0.033, moonPhase, pixel/0.033))*smoothstep(limit-0.004, limit+0.004, d.y);
}
#endif
vec3 skyRadiance(vec3 d) {
#ifdef KV_OVERWORLD
    vec3 solar = sunDir();
    vec3 c = skyAir(d, solar, rainStrength);
    c += skyDiscs(d, solar);
    float amount = stellarVisibility(d);
    if (amount>0.0) {
        vec3 g = galacticDirection(d);
        float pixelAngle = 2.0*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
        c += (milkyWay(g, pixelAngle)+KV_STARS*foregroundStars(g, pixelAngle))*amount;
    }
    c += auroraRadiance(d);
    return c;
#elif defined(KV_END)
    float pixelAngle = 2.0*length(gbufferProjectionInverse[1].xyz)/renderSize().y;
    vec3 centre, north;
    planetFrame(centre, north);
    bool limb = abs(dot(d, centre)-sqrt(1.0-RADIUS*RADIUS))<0.005;
    bool critical = abs(dot(d, sunDir())-cos(CRITICAL_ANGLE))<0.0015;
    bool edgeOn = abs(dot(d, north))<0.026 && abs(dot(centre, north))<0.07;
    if (!(limb || critical || edgeOn)) return voidSky(d, pixelAngle, true);
    vec3 c = vec3(0.0);
    for (int i = 0; i<4; i++) {
        vec2 stepUv = vec2(i&1, i>>1)*2.0-1.0;
        vec3 ray = worldRay((gl_FragCoord.xy+0.273*stepUv)*pixelSize());
        c += voidSky(ray, pixelAngle, true);
    }
    return c*0.25;
#else
    return fogColor*fogColor*0.42;
#endif
}
