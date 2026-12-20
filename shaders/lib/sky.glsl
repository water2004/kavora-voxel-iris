#include "/lib/galaxy.glsl"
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
    float t=pow(max(0.,1.-abs(d.y)),4.);
    return vec3(.011,.005,.033)+t*vec3(.11,.048,.17)+foregroundStars(d,2./viewHeight)*.6;
#else
    return fogColor*fogColor*.42;
#endif
}
