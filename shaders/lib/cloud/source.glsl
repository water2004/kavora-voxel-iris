#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"
vec3 airDiffuse() {return airLight(6)*KV_SKY; }
vec3 directLight() {return airLight(dot(sunDir(), keyDir())>0.0?0:1)/AIR_PI; }
float ozoneColumn(float h) {
    float q = clamp(h-25.0, -15.0, 15.0);
    return 7.5+q*(1.0-abs(q)/30.0);
}

// Use the local midpoint in the active world. For distant terrain integrate
// exp(-h/H) along a linear height ramp analytically. Curvature lowers that
// ramp by a parabola, with mean sag 2/3 of its midpoint value for flat rays.
// Weight the correction towards the dense endpoint on steep trajectories.
vec3 pathDensity(float h, float mu, float ds) {
    float mid = altitude(h, mu, 0.5*ds);
    if (ds <= 0.512) return profiles(mid);
    float end = altitude(h, mu, ds);
    float dh = abs(end-h);
    float sag = 0.5*(h+end)-mid;
    if (dh<0.01) return profiles(max(0.0, mid+sag/3.0));
    vec2 invH = vec2(0.125, 1.0/1.2);
    vec2 x = dh*invH;
    vec2 correction = 4.0*sag*inversesqrt(36.0+x*x);
    vec2 density = exp(min(vec2(1.0), (correction-min(h, end))*invH))*(1.0-exp(-x))/x;
    return vec3(min(density, vec2(1.0)), abs(ozoneColumn(h)-ozoneColumn(end))/dh);
}

// One segment with a constant incident field at the observer. Does not
// include local mist, in-scattering from blocks or a camera-path fog pass.
vec3 airPerspective(vec3 sceneLinear, vec3 ray, float meters) {
    float ds = max(0.0, meters)*0.001;
    vec3 density = pathDensity(airHeight(), ray.y, ds)*KV_AERIAL;
    vec3 tau = airExtinction(density, rainStrength)*ds;
    vec3 tr = exp(-tau);
    float c = dot(ray, sunDir());
    vec3 source = airSource(density, airPhase(c, rainStrength), rainStrength)*airLight(0)
                + airSource(density, airPhase(-c, rainStrength), rainStrength)*airLight(1)
                + airScattering(density, rainStrength)*airLight(5);
    return sceneLinear*tr + source*stepWeight(tau, tr, ds);
}

#include "/lib/cloud/haze.glsl"
