#include "/lib/dimensions.glsl"
in vec2 uv;
uniform sampler2D colortex3, colortex20;
#ifndef SSGI_FILTER_STRIDE
#define SSGI_FILTER_STRIDE 1.
uniform sampler2D colortex12;
/* RENDERTARGETS: 19 */
#define SSGI_IN colortex12
#else
uniform sampler2D colortex19;
/* RENDERTARGETS: 12 */
#define SSGI_IN colortex19
#endif
layout(location = 0) out vec4 filtered;

float linearZ(vec2 coord) {
    float z = textureLod(depthtex1, sceneUV(coord), 0.).r;
    if (z >= 1.) return 1e5;
    float ndcZ = z*2.-1.;
    return -(gbufferProjectionInverse[2].z*ndcZ+gbufferProjectionInverse[3].z)
         / (gbufferProjectionInverse[2].w*ndcZ+gbufferProjectionInverse[3].w);
}

void main() {
#ifndef KV_SSGI
    filtered = vec4(0.);
    return;
#else
    vec4 center = textureLod(SSGI_IN, uv, 0.);
    float z0 = linearZ(uv);
    if (z0>48.) {
        filtered = center;
        return;
    }
    ivec2 fullSize = ivec2(renderSize());
    ivec2 centerPx = clamp(ivec2(uv*vec2(fullSize)), ivec2(0), fullSize-1);
    vec4 centerMeta = texelFetch(colortex3, centerPx, 0);
    int centerMat = unpackSurfaceId(centerMeta);
    bool foliage0 = isFoliage(centerMat);
    vec3 n0 = octDecode(centerMeta.xy);
    float histCount = textureLod(colortex20, uv, 0.).w;
    float fresh = 1.-smoothstep(1., 6., histCount);

    vec2 texel = 1./vec2(textureSize(SSGI_IN, 0));
    float depthScale = 1./max(.06, (foliage0 ? .12 : mix(.05, .09, fresh))*z0);
    float normPow = mix(12., 6., fresh);

    vec4 sum = center;
    float weightSum = 1.;
    // A-Trous edge-preserving bilateral filter using geometric face normals.
    // Newly disoccluded pixels get wider spatial support while converged pixels stay crisp.
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            if (x == 0 && y == 0) continue;
            vec2 tc = uv+vec2(float(x), float(y))*texel*SSGI_FILTER_STRIDE;
            if (any(lessThan(tc, vec2(0.))) || any(greaterThan(tc, vec2(1.)))) continue;
            float z = linearZ(tc);
            float wz = exp(-abs(z-z0)*depthScale);
            ivec2 px = clamp(ivec2(tc*vec2(fullSize)), ivec2(0), fullSize-1);
            vec4 tapMeta = texelFetch(colortex3, px, 0);
            int tapMat = unpackSurfaceId(tapMeta);
            vec3 n = octDecode(tapMeta.xy);
            float nd = max(0., dot(n, n0));
            float wn = foliage0 ? (isFoliage(tapMat) ? (.55 + .45 * nd) : .35 + .35 * nd)
                                : pow(nd, normPow);
            float ws = x != 0 && y != 0 ? .5 : .75;
            float w = ws*wz*wn;
            if (w<1e-4) continue;
            sum += textureLod(SSGI_IN, tc, 0.)*w;
            weightSum += w;
        }
    }
    filtered = sum/weightSum;
#endif
}
