#ifndef KV_AURORA_GLSL
#define KV_AURORA_GLSL
#include "/lib/core/view.glsl"
#include "/lib/sky/climate.glsl"
uniform int worldDay;

float auroraHash3(vec3 p) {
    uvec3 v = uvec3(ivec3(p));
    uint h = v.x * 1664525u + v.y * 1013904223u + v.z * 747796405u;
    h = (h ^ (h >> 16u)) * 2246822519u;
    h = (h ^ (h >> 13u)) * 3266489917u;
    h ^= h >> 16u;
    return float(h & 16777215u) * (1.0 / 16777215.0);
}

float auroraNoise3(vec3 p) {
    vec3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = mix(auroraHash3(i), auroraHash3(i + vec3(1.0, 0.0, 0.0)), f.x);
    float b = mix(auroraHash3(i + vec3(0.0, 1.0, 0.0)), auroraHash3(i + vec3(1.0, 1.0, 0.0)), f.x);
    float c = mix(auroraHash3(i + vec3(0.0, 0.0, 1.0)), auroraHash3(i + vec3(1.0, 0.0, 1.0)), f.x);
    float d = mix(auroraHash3(i + vec3(0.0, 1.0, 1.0)), auroraHash3(i + vec3(1.0, 1.0, 1.0)), f.x);
    return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

float auroraSignedNoise(vec3 p) {
    return auroraNoise3(p) * 2.0 - 1.0;
}

float auroraSignedFbm(vec3 p) {
    float n = 0.0, w = 1.0;
    const mat2 rot = mat2(0.814, 0.581, -0.581, 0.814);
    for (int i = 0; i < 3; i++) {
        n += auroraSignedNoise(p) * w;
        p = vec3(rot * p.xy * 2.03 + vec2(3.7, 1.9), p.z * 2.0);
        w *= 0.62;
    }
    return n;
}

float auroraRidge(vec2 q, float time, float rise, out float fine) {
    // Domain-warped zero-crossing ridge produces organic, meandering magnetic curtains.
    vec2 warp = vec2(
        auroraSignedNoise(vec3(q * 3.6 + vec2(time * 0.04, 0.0), 1.3)),
        auroraSignedNoise(vec3(q * 3.6 + vec2(time * 0.03, 0.0), 6.7))
    );
    float n = auroraSignedFbm(vec3(q + warp * 0.16, time * 0.055));

    // Knife-sharp lower boundary widening softly with altitude.
    float width = 0.048 + rise * 0.055;
    float ridge = exp(-pow(abs(n) / width, 1.4));

    // High-contrast vertical ray striations along the curtain.
    float rayField = auroraSignedNoise(vec3(q * 24.0 + warp * 1.4, time * 0.045));
    fine = mix(0.20, 1.0, smoothstep(-0.30, 0.58, rayField));

    // Large-scale patch modulation so curtains break into natural arcs instead of filling the dome.
    float arc = smoothstep(-0.35, 0.45, auroraSignedNoise(vec3(q * 0.68, 11.4 + time * 0.008)));
    return ridge * fine * arc;
}

vec3 auroraRadiance(vec3 d) {
#if KV_AURORA_MODE == 0
    return vec3(0.0);
#else
    if (KV_AURORA <= 0.0 || d.y <= 0.015) return vec3(0.0);
    float night = (1.0 - smoothstep(-0.20, -0.04, sunDir().y)) * (1.0 - rainStrength) * (1.0 - rainStrength);
    if (night <= 0.001) return vec3(0.0);

    float daySeed = hash12(vec2(float(worldDay) + 0.37, float(KV_CLOUD_SEED) * 0.0013 + 7.1));
    float frost = viewerClimate().z;
#if KV_AURORA_MODE == 1
    // Random clear nights (~42% globally, ~78% in cold/snowy biomes).
    float threshold = mix(0.58, 0.22, frost);
    float presence = smoothstep(threshold, threshold + 0.18, daySeed) * (0.7 + 0.5 * fract(daySeed * 13.7));
#elif KV_AURORA_MODE == 2
    float presence = frost * (0.75 + 0.35 * daySeed);
#else
    float presence = 1.0;
#endif
    if (presence <= 0.001) return vec3(0.0);

    float time = frameTimeCounter * max(0.25, KV_WIND) * 0.65;
    float tint = fract(daySeed * 29.3) * 0.65;
    float angle = daySeed * 6.2831853;
    mat2 rotDay = mat2(cos(angle), -sin(angle), sin(angle), cos(angle));
    vec2 seedShift = vec2(2.3, 4.1) + vec2(fract(daySeed * 7.3), fract(daySeed * 17.9)) * 6.0;

    // Temporal IGN jitter rotates cleanly under TAA to eliminate slice banding.
    vec2 jPos = gl_FragCoord.xy + float(frameCounter & 63) * vec2(5.588238, 11.176476);
    float jitter = fract(52.9829189 * fract(dot(jPos, vec2(0.06711056, 0.00583715))));

    // Spherical-shell ray intersection (R = 6371 km, aurora band 105..235 km).
    // Gives true horizon curvature and natural magnetic-zenith corona convergence overhead.
    const float R = 6371.0;
    const int LAYERS = 18;
    vec3 curtain = vec3(0.0);

    for (int i = 0; i < LAYERS; i++) {
        float u = (float(i) + jitter) / float(LAYERS);
        float rise = mix(u, u * u, 0.52);
        float stepW = mix(1.0, 2.0 * u, 0.52);

        float H = mix(105.0, 235.0, rise);
        float tShell = sqrt(R * R * d.y * d.y + 2.0 * R * H + H * H) - R * d.y;
        float distFade = exp(-tShell * 0.0011);

        vec2 q = rotDay * (d.xz * (tShell * 0.0052)) + seedShift;
        float fine;
        float r = auroraRidge(q, time, rise, fine);
        if (r <= 0.0005) continue;

        // Bright rays reach higher than dim gaps; sharp bottom edge + soft upper tail.
        float decay = mix(4.2, 2.7, fine);
        float vert = smoothstep(0.0, 0.035, rise) * exp(-rise * decay);

        vec3 green = mix(vec3(0.025, 0.82, 0.42), vec3(0.12, 0.26, 0.62), smoothstep(0.06, 0.74, rise));
        vec3 blue = mix(vec3(0.05, 0.42, 1.0), vec3(0.68, 0.14, 0.74), smoothstep(0.04, 0.78, rise));
        vec3 ink = mix(green, blue, tint);

        // Subtle nitrogen crimson/magenta rim exclusively along bright active lower edges.
        float lowerRim = exp(-rise * 26.0) * smoothstep(0.42, 0.92, r);
        ink += vec3(0.78, 0.10, 0.42) * lowerRim * 0.55;

        curtain += ink * (r * vert * stepW * distFade);
    }

    // Soft linear HDR compression preserving vibrant color under AgX without clipping white.
    float horizon = smoothstep(0.015, 0.16, d.y);
    vec3 hdr = (1.0 - exp(-curtain * 0.48)) * (0.36 * KV_AURORA * night * presence * horizon);
    return hdr;
#endif
}
#endif
