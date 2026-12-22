#include "/lib/core/dimensions.glsl"
in vec2 uv;
uniform sampler2D colortex3, colortex10, colortex19, colortex20, shadowRanks;
#ifdef KV_UPSCALE
uniform sampler2D colortex18;
#endif
/* RENDERTARGETS: 12,20 */
layout(location = 0) out vec4 ssgi;
layout(location = 1) out vec4 ssgiMeta;

float viewDepthAt(vec2 coord) {
    float z = textureLod(depthtex1, sceneUV(coord), 0.0).r;
    if (z >= 1.0 || z<0.56) return -1e5;
    float ndcZ = z*2.0-1.0;
    return (gbufferProjectionInverse[2].z*ndcZ+gbufferProjectionInverse[3].z)
         / (gbufferProjectionInverse[2].w*ndcZ+gbufferProjectionInverse[3].w);
}

void main() {
    ssgi = vec4(0.0);
    ssgiMeta = vec4(0.0);
#ifdef KV_SSGI
    vec3 p;
    if (!surfaceAt(uv, false, p)) return;
    ivec2 fullSize = ivec2(renderSize());
    ivec2 fullPx = clamp(ivec2(uv*vec2(fullSize)), ivec2(0), fullSize-1);
    vec4 meta = texelFetch(colortex3, fullPx, 0);
    int matId = unpackSurfaceId(meta);
    if (matId == MAT_HAND) return;
    bool foliage = isFoliage(matId);

    float camDist = length(p);
    float rangeFade = 1.0-smoothstep(28.0, 44.0, camDist);
    if (rangeFade <= 0.0) return;

    // Trace in the geometric face hemisphere so normal/POM bumps do not break spatial filtering.
    // Bias thin foliage hemispheres upward so crossed blades gather smooth omnidirectional bounce.
    vec3 geoN = octDecode(meta.xy);
    vec3 n = foliage ? safeUnit(mix(geoN, vec3(0.0, 1.0, 0.0), 0.65)) : geoN;
    vec3 vPos = (gbufferModelView*vec4(p, 1.0)).xyz;
    vec3 vN = safeUnit(mat3(gbufferModelView)*n);

    vec3 up = abs(vN.z)<0.95 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
    vec3 T = normalize(cross(up, vN));
    vec3 B = cross(vN, T);

    vec3 origin = vPos+vN*(0.028+0.004*camDist);
    vec2 cj = currentJitter();
    vec3 camDelta = cameraPosition-previousCameraPosition;
    bool validHistory = frameCounter>1 && length(camDelta)<12.0;

    const int RAYS = 4;
    const int STEPS = 8;
    const float MAX_DIST = 2.4;

    // Blue-noise spatiotemporal offsets cancel cleanly under temporal + spatial filtering.
    ivec2 px = ivec2(gl_FragCoord.xy);
    vec2 rank = texelFetch(shadowRanks, px%textureSize(shadowRanks, 0), 0).rg;
    vec2 bn = fract((rank*255.0+0.5)/256.0+float(frameCounter&63)*vec2(0.75487767, 0.56984029));

    vec3 bounce = vec3(0.0);
    float occ = 0.0;

    for (int r = 0; r<RAYS; r++) {
        float u1 = fract(bn.x+float(r)*0.25);
        float u2 = fract(bn.y+float(r)*0.61803398);
        float phi = u1*6.2831853;
        float sinT = sqrt(u2);
        float cosT = sqrt(max(0.0, 1.0-u2));
        vec3 vDir = T*(cos(phi)*sinT)+B*(sin(phi)*sinT)+vN*cosT;

        float stepNoise = fract(bn.x+bn.y+float(r)*0.381966);
        for (int i = 0; i<STEPS; i++) {
            float t = (float(i)+0.25+0.75*stepNoise)/float(STEPS);
            float dist = mix(t, t*t, 0.55)*MAX_DIST;
            vec3 sampleView = origin+vDir*dist;
            if (sampleView.z >= -0.05) break;

            vec4 clip = gbufferProjection*vec4(sampleView, 1.0);
            vec2 tc = clip.xy/max(clip.w, 1e-5)*0.5+0.5+cj;
            if (any(lessThan(tc, vec2(0.0))) || any(greaterThan(tc, vec2(1.0)))) break;

            float hitZ = viewDepthAt(tc);
            if (hitZ<-1e4) continue;

            float diff = hitZ-sampleView.z;
            float thick = 0.12+0.14*dist+0.015*camDist;
            if (diff>0.016 && diff<thick) {
                float w = 1.0-smoothstep(0.55, 1.0, t);
                occ += w;
                if (validHistory) {
                    vec3 hitView = sampleView*(hitZ/sampleView.z);
                    vec3 hitWorld = (gbufferModelViewInverse*vec4(hitView, 1.0)).xyz;
                    vec3 hitPrev = hitWorld+camDelta;
                    vec4 oldClip = gbufferPreviousProjection*gbufferPreviousModelView*vec4(hitPrev, 1.0);
                    vec2 oldUV = oldClip.xy/max(oldClip.w, 1e-4)*0.5+0.5;
                    if (oldClip.w>0.0 && all(greaterThan(oldUV, vec2(0.0))) && all(lessThan(oldUV, vec2(1.0)))) {
                        vec4 prev = textureLod(colortex10, oldUV, 0.0);
#ifdef KV_UPSCALE
                        float prevRange = textureLod(colortex18, oldUV, 0.0).r;
#else
                        float prevRange = prev.w;
#endif
                        float expectedRange = length(hitPrev);
                        if (prevRange>0.0 && abs(prevRange-expectedRange)<max(0.25, 0.18*expectedRange)) {
                            vec3 rad = max(prev.rgb, vec3(0.0));
                            float lum = luminance(rad);
                            if (lum>1.8) rad *= 1.8/lum;
                            bounce += rad*w;
                        }
                    }
                }
                break;
            }
        }
    }

    bounce /= float(RAYS);
    occ /= float(RAYS);
    vec4 cur = vec4(bounce*rangeFade, clamp(occ*rangeFade, 0.0, 1.0));

    // Dedicated world-space temporal reprojection so SSGI accumulates cleanly while moving.
    float newCount = 1.0;
    vec4 resolved = cur;
    if (validHistory) {
        vec3 pPrev = p+camDelta;
        vec4 prevClip = gbufferPreviousProjection*gbufferPreviousModelView*vec4(pPrev, 1.0);
        vec2 prevUV = prevClip.xy/max(prevClip.w, 1e-4)*0.5+0.5;
        if (prevClip.w>0.0 && all(greaterThan(prevUV, vec2(0.0))) && all(lessThan(prevUV, vec2(1.0)))) {
            ivec2 hSize = textureSize(colortex19, 0);
            vec2 fpx = prevUV*vec2(hSize)-0.5;
            ivec2 base = ivec2(floor(fpx));
            vec2 frac = fpx-vec2(base);
            float expectedRange = length(pPrev);
            float maxDiff = max(0.16, (foliage ? 0.16 : 0.07)*expectedRange);
            float minDot = foliage ? 0.35 : 0.78;

            vec4 histSum = vec4(0.0);
            float countSum = 0.0;
            float wSum = 0.0;
            for (int iy = 0; iy <= 1; iy++) {
                for (int ix = 0; ix <= 1; ix++) {
                    ivec2 ip = base+ivec2(ix, iy);
                    if (ip.x<0 || ip.y<0 || ip.x >= hSize.x || ip.y >= hSize.y) continue;
                    vec4 pm = texelFetch(colortex20, ip, 0);
                    if (pm.x <= 0.0 || pm.w <= 0.0) continue;
                    float rd = abs(pm.x-expectedRange);
                    if (rd >= maxDiff) continue;
                    float nd = dot(octDecode(pm.yz), geoN);
                    if (nd<minDot) continue;
                    float bw = (ix == 0 ? 1.0-frac.x : frac.x)*(iy == 0 ? 1.0-frac.y : frac.y);
                    float w = bw*(1.0-rd/maxDiff);
                    histSum += texelFetch(colortex19, ip, 0)*w;
                    countSum += pm.w*w;
                    wSum += w;
                }
            }
            if (wSum>0.01) {
                vec4 hist = histSum/wSum;
                float prevCount = min(countSum/wSum, 16.0);
                float alpha = max(1.0/(prevCount+1.0), 0.075);
                resolved = mix(hist, cur, alpha);
                newCount = min(prevCount+1.0, 16.0);
            }
        }
    }

    ssgi = resolved;
    ssgiMeta = vec4(camDist, meta.xy, newCount);
#endif
}
