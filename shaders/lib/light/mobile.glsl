#include "/lib/light/daylight.glsl"
uniform vec3 heldBlockLightColor, heldBlockLightColor2;

vec3 movingVisibility(vec3 p, vec3 delta, vec3 d, float radius) {
    vec3 axis = abs(d.y)<0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
    vec3 a = normalize(cross(d, axis))*(0.5*radius);
    vec3 b = cross(d, a);
    vec3 tr = vec3(0.0);
    for (int i = 0; i<4; i++) {
        vec3 sampleDelta = delta+((i&1) != 0 ? a : -a)+(i >= 2 ? b : -b);
        tr += lampSegment(p, sampleDelta, ivec3(-1));
    }
    return tr*0.25;
}

// Probes need one finite segment and an incident first moment. Primary
// surfaces integrate the source footprint and its specular lobe directly.
vec3 movingLight(vec3 p, vec3 n, bool probe, Highlight h, inout vec3 specular, inout vec3 first) {
    vec3 sum = vec3(0.0);
    if (!has_moving_lights()) return sum;
    for (int hand = 0; hand<2; hand++) {
        int id = hand == 0 ? heldItemId : heldItemId2;
        float level = opticalLevel(id, float(hand == 0 ? heldBlockLightValue : heldBlockLightValue2))/15.0;
        if (level <= 0.0) continue;
        // Iris exposes the two items and the eye transform. Use HeldLights'
        // resting pose when the animated item transform isn't available.
        vec3 forward = -gbufferModelViewInverse[2].xyz;
        vec3 side = gbufferModelViewInverse[0].xyz;
        vec3 rest = 0.5*forward+side*(hand == 0 ? 0.34 : -0.34)-vec3(0.0, 0.37, 0.0);
        vec3 tint = hand == 0 ? heldBlockLightColor : heldBlockLightColor2;
        vec4 power = vec4(id>0 ? lampFlux(id) : tint, 0.083);
        vec3 delta = eyePoint()+rest-p;
        float r2 = dot(delta, delta);
        float intensity = lampIntensity(level, r2);
        if (intensity <= 0.0) continue;
        vec3 d = delta*inversesqrt(max(0.000001, r2));
        float factor = probe ? 0.25 : dot(n, d);
        if (factor <= 0.0) continue;
        vec3 trans = probe ? lampSegment(p, delta, ivec3(-1)) : movingVisibility(p, delta, d, power.w);
        vec3 source = KV_HELD*power.rgb*intensity*trans;
        sum += source*factor;
        if (probe) first += d*(luminance(source)*factor);
        if (h.alpha2>0.0) specular += source*max(0.0, dot(h.normal, d))*ggx(h, d, power.w*power.w/(r2+power.w*power.w));
    }
    return sum;
}
