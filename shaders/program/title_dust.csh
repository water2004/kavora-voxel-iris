#include "/lib/title.glsl"
layout(local_size_x=16,local_size_y=8) in;
const ivec3 workGroups=ivec3(43,8,1);
layout(std430,binding=1) readonly buffer Meter { vec4 exposure; float titleTime; };
#ifdef KV_TITLE
layout(std430,binding=13) buffer TitlePixels { uint titlePixels[]; };
#endif

void main() {
#ifdef KV_TITLE
    float t = titleTime;
    if (t < 2.74 || t > 5.45) return;

    ivec2 id = ivec2(gl_GlobalInvocationID.xy);
    if (id.x >= 677 || id.y >= 58) return;

    vec2 cellId = vec2(id);
    vec2 q = vec2(KV_TITLE_OX, KV_TITLE_OY) + (cellId + .5) * KV_TITLE_STEP;
    if (titleSdAll(q) > 0.) return;

    float rnd;
    float departT = titleCellDepart(cellId, q, rnd);
    if (t < departT) return;

    float u = t - departT;
    float prog = clamp(u / 1.85, 0., 1.);
    if (prog >= 1.) return;

    // Deterministic isotropic 3D scatter direction + phase + cyan tint.
    float h1 = hash12(cellId + vec2(73.1, 19.7));
    float h2 = hash12(cellId + vec2(31.4, 89.2));
    float tintRnd = hash12(cellId + vec2(57.8, 11.3));
    float phase = hash12(cellId + vec2(93.6, 47.1)) * 6.2831853;

    float th = h1 * 6.2831853;
    float cz = 2. * h2 - 1.;
    float sr = sqrt(max(0., 1. - cz * cz));
    vec3 aDir = vec3(sr * cos(th), sr * sin(th), cz);

    vec3 tgt = vec3(q * .92 + vec2(0., .25), 0.);
    vec3 wind = vec3(5.2, 2.0, (rnd - .5) * 3.0) * (prog * prog * 1.2 + prog * .32);
    vec3 turb = vec3(sin(u * 3. + phase), cos(u * 2.4 + phase * 1.4), sin(u * 2. + rnd * 6.)) * (.38 * prog);
    vec3 pos = tgt + wind + turb + aDir * (1.45 * prog);

    // Perspective projection matching overlayTitle (camera z = 14.5, fov = 45°).
    float camZ = 14.5 - pos.z;
    if (camZ <= 1.5) return;

    float aspect = viewWidth / max(viewHeight, 1.);
    float halfHAtZ = camZ * .41421356;
    vec2 ndc = vec2(pos.x / (halfHAtZ * aspect), pos.y / halfHAtZ);
    if (abs(ndc.x) > 1.02 || abs(ndc.y) > 1.02) return;

    vec2 screenPx = (ndc * .5 + .5) * vec2(viewWidth, viewHeight);
    float alpha = (1. - smoothstep(.18, 1.0, prog)) * smoothstep(1.5, 3.0, camZ);
    if (alpha < .005) return;

    float flight = smoothstep(0., .16, prog);
    float tint = flight * smoothstep(.42, .98, tintRnd);
    uint t8 = uint(clamp(tint * 255. + .5, 0., 255.));

    // Crisp fine dust particle matching 1.5px HiDPI preview (avoids sub-1px pixel-center dropout).
    float radPx = clamp(1.25 * max(viewHeight / 1080., .95) * (14.5 / camZ), 1.05, 3.0);
    int rCeil = int(ceil(radPx));
    ivec2 center = ivec2(floor(screenPx));
    ivec2 res = ivec2(int(viewWidth), int(viewHeight));

    uint frameTag = uint(frameCounter & 65535) << 16u;
    for (int oy = -rCeil; oy <= rCeil; oy++) {
        for (int ox = -rCeil; ox <= rCeil; ox++) {
            ivec2 ip = center + ivec2(ox, oy);
            if (ip.x < 0 || ip.y < 0 || ip.x >= res.x || ip.y >= res.y) continue;
            float d = length(vec2(ip) + .5 - screenPx) / max(radPx, .5);
            if (d >= 1.) continue;
            float a = smoothstep(1., .30, d) * alpha;
            uint a8 = uint(clamp(a * 255. + .5, 0., 255.));
            if (a8 > 0u) atomicMax(titlePixels[ip.y * res.x + ip.x], frameTag | (a8 << 8u) | t8);
        }
    }
#endif
}
