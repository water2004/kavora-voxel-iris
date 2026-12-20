#ifdef KV_END
#include "/lib/void.glsl"
#else
#include "/lib/galaxy.glsl"
#endif
vec3 skyRadiance(vec3 d) {
#ifdef KV_OVERWORLD
    vec3 solar=sunDir();
    vec3 c=skyAir(d,solar,rainStrength);
    float cosAngle=dot(d,solar);
    float width=.038*length(gbufferProjectionInverse[1].xyz)/viewHeight;
    c+=airLight(0)*smoothstep(.99983-width,.99983+width,cosAngle)*5.;
    c+=airLight(1)*smoothstep(.99956-width,.99956+width,-cosAngle)*4.;
    float amount=stellarVisibility(d);
    if(amount>0.) {
        vec3 g=galacticDirection(d);
        float pixelAngle=2.*length(gbufferProjectionInverse[1].xyz)/viewHeight;
        c+=(milkyWay(g,pixelAngle)+KV_STARS*foregroundStars(g,pixelAngle))*amount;
    }
    return c;
#elif defined(KV_END)
    float pixelAngle=2.*length(gbufferProjectionInverse[1].xyz)/viewHeight;
    vec3 centre,north;
    planetFrame(centre,north);
    bool limb=abs(dot(d,centre)-sqrt(1.-RADIUS*RADIUS))<.005;
    bool critical=abs(dot(d,sunDir())-cos(CRITICAL_ANGLE))<.0015;
    bool edgeOn=abs(dot(d,north))<.026 && abs(dot(centre,north))<.07;
    if(!(limb || critical || edgeOn)) return voidSky(d,pixelAngle,true);
    vec3 c=vec3(0.);
    for(int i=0;i<4;i++){
        vec2 stepUv=vec2(i&1,i>>1)*2.-1.;
        vec3 ray=worldRay((gl_FragCoord.xy+.273*stepUv)*pixelSize());
        c+=voidSky(ray,pixelAngle,true);
    }
    return c*.25;
#else
    return fogColor*fogColor*.42;
#endif
}
