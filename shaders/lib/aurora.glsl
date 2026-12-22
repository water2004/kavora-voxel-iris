#ifndef KV_AURORA_GLSL
#define KV_AURORA_GLSL
#include "/lib/view.glsl"
#include "/lib/climate.glsl"
uniform int worldDay;

float auroraHash3(vec3 p) {
    uvec3 v = uvec3(ivec3(p));
    uint h = v.x * 1664525u + v.y * 1013904223u + v.z * 747796405u;
    h = (h ^ (h >> 16u)) * 2246822519u;
    h = (h ^ (h >> 13u)) * 3266489917u;
    h ^= h >> 16u;
    return float(h & 16777215u) * (1. / 16777215.);
}

float auroraNoise3(vec3 p) {
    vec3 i = floor(p), f = fract(p);
    f = f * f * (3. - 2. * f);
    float a = mix(auroraHash3(i), auroraHash3(i + vec3(1., 0., 0.)), f.x);
    float b = mix(auroraHash3(i + vec3(0., 1., 0.)), auroraHash3(i + vec3(1., 1., 0.)), f.x);
    float c = mix(auroraHash3(i + vec3(0., 0., 1.)), auroraHash3(i + vec3(1., 0., 1.)), f.x);
    float d = mix(auroraHash3(i + vec3(0., 1., 1.)), auroraHash3(i + vec3(1., 1., 1.)), f.x);
    return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

float auroraSignedNoise(vec3 p) {
    return auroraNoise3(p) * 2. - 1.;
}

float auroraSignedFbm(vec3 p) {
    float n = 0., w = 1.;
    const mat2 rot = mat2(.814, .581, -.581, .814);
    for (int i = 0; i < 3; i++) {
        n += auroraSignedNoise(p) * w;
        p = vec3(rot * p.xy * 2.03 + vec2(3.7, 1.9), p.z * 2.);
        w *= .62;
    }
    return n;
}

float auroraRidge(vec2 q, float time, float rise, out float fine) {
    // Domain-warped zero-crossing ridge produces organic, meandering magnetic curtains.
    vec2 warp = vec2(
        auroraSignedNoise(vec3(q * 3.6 + vec2(time * .04, 0.), 1.3)),
        auroraSignedNoise(vec3(q * 3.6 + vec2(time * .03, 0.), 6.7))
    );
    float n = auroraSignedFbm(vec3(q + warp * .16, time * .055));

    // Knife-sharp lower boundary widening softly with altitude.
    float width = .048 + rise * .055;
    float ridge = exp(-pow(abs(n) / width, 1.4));

    // High-contrast vertical ray striations along the curtain.
    float rayField = auroraSignedNoise(vec3(q * 24. + warp * 1.4, time * .045));
    fine = mix(.20, 1., smoothstep(-.30, .58, rayField));

    // Large-scale patch modulation so curtains break into natural arcs instead of filling the dome.
    float arc = smoothstep(-.35, .45, auroraSignedNoise(vec3(q * .68, 11.4 + time * .008)));
    return ridge * fine * arc;
}

vec3 auroraRadiance(vec3 d) {
#if KV_AURORA_MODE == 0
    return vec3(0.);
#else
    if (KV_AURORA <= 0. || d.y <= .015) return vec3(0.);
    float night = (1. - smoothstep(-.20, -.04, sunDir().y)) * (1. - rainStrength) * (1. - rainStrength);
    if (night <= .001) return vec3(0.);

    float daySeed = hash12(vec2(float(worldDay) + .37, float(KV_CLOUD_SEED) * .0013 + 7.1));
    float frost = viewerClimate().z;
#if KV_AURORA_MODE == 1
    // Random clear nights (~42% globally, ~78% in cold/snowy biomes).
    float threshold = mix(.58, .22, frost);
    float presence = smoothstep(threshold, threshold + .18, daySeed) * (.7 + .5 * fract(daySeed * 13.7));
#elif KV_AURORA_MODE == 2
    float presence = frost * (.75 + .35 * daySeed);
#else
    float presence = 1.;
#endif
    if (presence <= .001) return vec3(0.);

    float time = frameTimeCounter * max(.25, KV_WIND) * .65;
    float tint = fract(daySeed * 29.3) * .65;
    float angle = daySeed * 6.2831853;
    mat2 rotDay = mat2(cos(angle), -sin(angle), sin(angle), cos(angle));
    vec2 seedShift = vec2(2.3, 4.1) + vec2(fract(daySeed * 7.3), fract(daySeed * 17.9)) * 6.;

    // Temporal IGN jitter rotates cleanly under TAA to eliminate slice banding.
    vec2 jPos = gl_FragCoord.xy + float(frameCounter & 63) * vec2(5.588238, 11.176476);
    float jitter = fract(52.9829189 * fract(dot(jPos, vec2(.06711056, .00583715))));

    // Spherical-shell ray intersection (R = 6371 km, aurora band 105..235 km).
    // Gives true horizon curvature and natural magnetic-zenith corona convergence overhead.
    const float R = 6371.;
    const int LAYERS = 18;
    vec3 curtain = vec3(0.);

    for (int i = 0; i < LAYERS; i++) {
        float u = (float(i) + jitter) / float(LAYERS);
        float rise = mix(u, u * u, .52);
        float stepW = mix(1., 2. * u, .52);

        float H = mix(105., 235., rise);
        float tShell = sqrt(R * R * d.y * d.y + 2. * R * H + H * H) - R * d.y;
        float distFade = exp(-tShell * .0011);

        vec2 q = rotDay * (d.xz * (tShell * .0052)) + seedShift;
        float fine;
        float r = auroraRidge(q, time, rise, fine);
        if (r <= .0005) continue;

        // Bright rays reach higher than dim gaps; sharp bottom edge + soft upper tail.
        float decay = mix(4.2, 2.7, fine);
        float vert = smoothstep(0., .035, rise) * exp(-rise * decay);

        vec3 green = mix(vec3(.025, .82, .42), vec3(.12, .26, .62), smoothstep(.06, .74, rise));
        vec3 blue  = mix(vec3(.05, .42, 1.0),  vec3(.68, .14, .74), smoothstep(.04, .78, rise));
        vec3 ink = mix(green, blue, tint);

        // Subtle nitrogen crimson/magenta rim exclusively along bright active lower edges.
        float lowerRim = exp(-rise * 26.) * smoothstep(.42, .92, r);
        ink += vec3(.78, .10, .42) * lowerRim * .55;

        curtain += ink * (r * vert * stepW * distFade);
    }

    // Soft linear HDR compression preserving vibrant color under AgX without clipping white.
    float horizon = smoothstep(.015, .16, d.y);
    vec3 hdr = (1. - exp(-curtain * .48)) * (.36 * KV_AURORA * night * presence * horizon);
    return hdr;
#endif
}
#endif
