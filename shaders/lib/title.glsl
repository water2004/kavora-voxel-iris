#ifndef KV_TITLE_GLSL
#define KV_TITLE_GLSL
#include "/lib/view.glsl"

const float KV_TITLE_STEP = .018;
const float KV_TITLE_OX   = -6.05;
const float KV_TITLE_OY   = -.52;
const float KV_TITLE_HALFH = 6.006097;

float titleSeg(vec2 p, vec2 a, vec2 b) {
    vec2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / dot(ba, ba), 0., 1.);
    return length(pa - ba * h);
}

float titleBox(vec2 p, vec2 b) {
    vec2 d = abs(p) - b;
    return length(max(d, 0.)) + min(max(d.x, d.y), 0.);
}

// Clean geometric sans-serif SDF for "KAVORA"
float titleSdKavora(vec2 q) {
    if (q.x < -6.3 || q.x > .3 || abs(q.y) > .7) return 10.;
    float d = 10.;
    vec2 k = q - vec2(-5.58, 0.);
    d = min(d, titleSeg(k, vec2(-.28, -.46), vec2(-.28, .46)));
    d = min(d, titleSeg(k, vec2(-.26, -.02), vec2(.28, .46)));
    d = min(d, titleSeg(k, vec2(-.04, .17), vec2(.30, -.46)));
    vec2 a1 = q - vec2(-4.54, 0.);
    d = min(d, titleSeg(a1, vec2(-.30, -.46), vec2(0., .46)));
    d = min(d, titleSeg(a1, vec2(.30, -.46), vec2(0., .46)));
    d = min(d, titleSeg(a1, vec2(-.18, -.14), vec2(.18, -.14)));
    vec2 v = q - vec2(-3.50, 0.);
    d = min(d, titleSeg(v, vec2(-.30, .46), vec2(0., -.46)));
    d = min(d, titleSeg(v, vec2(.30, .46), vec2(0., -.46)));
    vec2 o = q - vec2(-2.46, 0.);
    d = min(d, abs(titleBox(o, vec2(.02, .14)) - .32));
    vec2 r = q - vec2(-1.42, 0.);
    d = min(d, titleSeg(r, vec2(-.27, -.46), vec2(-.27, .46)));
    d = min(d, titleSeg(r, vec2(-.27, .46), vec2(.04, .46)));
    d = min(d, titleSeg(r, vec2(-.27, -.02), vec2(.04, -.02)));
    vec2 ra = r - vec2(.04, .22);
    float arc = ra.x >= 0. ? abs(length(ra) - .24)
                           : min(length(ra - vec2(0., .24)), length(ra - vec2(0., -.24)));
    d = min(d, arc);
    d = min(d, titleSeg(r, vec2(.03, -.02), vec2(.29, -.46)));
    vec2 a2 = q - vec2(-.38, 0.);
    d = min(d, titleSeg(a2, vec2(-.30, -.46), vec2(0., .46)));
    d = min(d, titleSeg(a2, vec2(.30, -.46), vec2(0., .46)));
    d = min(d, titleSeg(a2, vec2(-.18, -.14), vec2(.18, -.14)));
    return d - .045;
}

// Hard bold square-block SDF for "VOXEL"
float titleSdVoxel(vec2 q) {
    if (q.x < .4 || q.x > 6.4 || abs(q.y) > .7) return 10.;
    float d = 10.;
    vec2 v = q - vec2(1.15, 0.);
    {
        vec2 u = vec2(abs(v.x), v.y);
        float dOut = dot(u - vec2(.11, -.50), normalize(vec2(1.0, -.31)));
        float dIn  = dot(u - vec2(0., -.16), normalize(vec2(-.66, .20)));
        d = min(d, max(abs(v.y) - .50, max(dOut, dIn)));
    }
    vec2 o = q - vec2(2.27, 0.);
    d = min(d, max(titleBox(o, vec2(.42, .50)), -titleBox(o, vec2(.21, .29))));
    vec2 x = q - vec2(3.39, 0.);
    {
        vec2 u = abs(x);
        float diag = abs(dot(u, normalize(vec2(.50, -.31)))) - .108;
        d = min(d, max(max(u.y - .50, u.x - .42), diag));
    }
    vec2 e = q - vec2(4.51, 0.);
    d = min(d, min(
        min(titleBox(e - vec2(-.315, 0.), vec2(.105, .50)), titleBox(e - vec2(0., .395), vec2(.42, .105))),
        min(titleBox(e - vec2(-.04, 0.), vec2(.38, .10)), titleBox(e - vec2(0., -.395), vec2(.42, .105)))
    ));
    vec2 l = q - vec2(5.63, 0.);
    d = min(d, min(titleBox(l - vec2(-.315, 0.), vec2(.105, .50)), titleBox(l - vec2(0., -.395), vec2(.42, .105))));
    return d;
}

float titleSdAll(vec2 q) {
    return min(titleSdKavora(q), titleSdVoxel(q));
}

float titleCellDepart(vec2 cellId, vec2 cellCenterQ, out float rnd) {
    float xCell = clamp((cellCenterQ.x + 6.0) / 12.0, 0., 1.);
    rnd = hash12(cellId + vec2(17.3, 41.9));
    return 2.75 + xCell * .68 + rnd * .42;
}

vec3 overlayTitle(vec3 c, vec2 coord, float t, uint dustPacked) {
    float aspect = viewWidth / max(viewHeight, 1.);
    vec2 worldP = (coord - .5) * 2. * vec2(KV_TITLE_HALFH * aspect, KV_TITLE_HALFH);
    vec2 q = (worldP - vec2(0., .25)) / .92;

    float fadeIn = smoothstep(.15, .95, t);
    float env = fadeIn * (1. - smoothstep(4.2, 5.3, t));
    float band = exp(-dot(worldP * vec2(.14, .42), worldP * vec2(.14, .42)));
    c *= 1. - band * .36 * env;

    // 1. Razor-sharp pure-white SDF letters with 1:1 micro-cell handoff on exit.
    float dAll = titleSdAll(q);
    float aa = max(2. * KV_TITLE_HALFH / (max(viewHeight, 1.) * .92) * 1.15, .01);
    vec2 cellId = floor((q - vec2(KV_TITLE_OX, KV_TITLE_OY)) / KV_TITLE_STEP);
    vec2 cellCenterQ = vec2(KV_TITLE_OX, KV_TITLE_OY) + (cellId + .5) * KV_TITLE_STEP;
    float rnd;
    float departT = titleCellDepart(cellId, cellCenterQ, rnd);
    float cellAlive = step(t, departT);

    float mask = smoothstep(aa, -aa, dAll) * fadeIn * cellAlive;
    if (mask > .001) {
        c = mix(c, vec3(.97, .985, 1.0), mask);
    }

    // 2. Detached 1.5px wind-blown dust particles splatted by title_dust.csh.
    if (dustPacked != 0u && (dustPacked >> 16u) == uint(frameCounter & 65535)) {
        float pa = float((dustPacked >> 8u) & 255u) / 255.;
        float pt = float(dustPacked & 255u) / 255.;
        vec3 pCol = mix(vec3(.97, .985, 1.0), vec3(.58, .92, 1.0), pt);
        c = mix(c, pCol, pa);
    }

    return clamp(c, 0., 1.);
}
#endif
