#include "/lib/core/dimensions.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"

in vec2 uv;
uniform sampler2D colortex0, colortex1, colortex2, colortex3, colortex12;

/* RENDERTARGETS: 6,0,2 */
layout(location = 0) out vec4 lit;
layout(location = 1) out vec4 camera;
layout(location = 2) out vec4 reflected;

#ifdef KV_SSGI
vec4 sampleSSGI(vec2 coord, float dist, vec3 geomNormal, bool foliage) {
    if (dist > 45.0) return vec4(0.0);
    vec2 halfSize = vec2(textureSize(colortex12, 0));
    ivec2 fullSize = ivec2(renderSize());
    vec2 pos = coord * halfSize - 0.5;
    vec2 baseUV = (floor(pos) + 0.5) / halfSize;
    vec2 stepUV = 1.0 / halfSize;
    float depthScale = 1.0 / max(0.06, (foliage ? 0.12 : 0.06) * dist);

    float pz = gbufferProjectionInverse[2].z, p3z = gbufferProjectionInverse[3].z;
    float pw = gbufferProjectionInverse[2].w, p3w = gbufferProjectionInverse[3].w;

    vec4 sum = vec4(0.0);
    float weightSum = 0.0;
    for (int y = 0; y <= 1; y++) {
        for (int x = 0; x <= 1; x++) {
            vec2 tapUV = clamp(baseUV + vec2(float(x), float(y)) * stepUV, stepUV * 0.5, 1.0 - stepUV * 0.5);
            float z = textureLod(depthtex1, sceneUV(tapUV), 0.0).r;
            if (z >= 1.0) continue;
            float ndcZ = z * 2.0 - 1.0;
            float tapDist = -(pz * ndcZ + p3z) / (pw * ndcZ + p3w);
            ivec2 px = clamp(ivec2(tapUV * vec2(fullSize)), ivec2(0), fullSize - 1);
            vec3 tapNormal = octDecode(texelFetch(colortex3, px, 0).xy);
            float nd = max(0.0, dot(tapNormal, geomNormal));
            float normalWeight = foliage ? (0.5 + 0.5 * nd) : pow(nd, 8.0);
            float weight = exp(-abs(tapDist - dist) * depthScale) * normalWeight;
            sum += textureLod(colortex12, tapUV, 0.0) * weight;
            weightSum += weight;
        }
    }
    return weightSum > 1e-4 ? sum / weightSum : textureLod(colortex12, coord, 0.0);
}
#endif

void main() {
    vec3 worldPos;
    if (!surfaceAt(uv, false, worldPos)) {
        lit = vec4(skyRadiance(worldRay(uv)), 0.0);
        camera = lit;
        reflected = vec4(0.0);
        return;
    }

    vec4 albedoAO = textureLod(colortex0, sceneUV(uv), 0.0);
    vec4 surfaceInfo = textureLod(colortex1, sceneUV(uv), 0.0);
    vec4 faceMeta = texelFetch(colortex3, ivec2(gl_FragCoord.xy), 0);
    vec4 pbr = textureLod(colortex2, sceneUV(uv), 0.0);

    vec3 geomNormal = octDecode(faceMeta.xy);
    vec3 shadingNormal = octDecode(surfaceInfo.xy);
    vec3 viewDir = normalize(-worldPos);

    int matId = unpackSurfaceId(faceMeta);
    float emissionLevel = unpackEmissionLevel(faceMeta);
    float reliefVisibility = unpackReliefVisibility(faceMeta);
    float maskFill = unpackMaskFill(faceMeta);
    float skyLight = surfaceInfo.w;
#ifdef KV_END
    skyLight = 1.0;
#endif

    float waterDepth = 0.0;
    bool underWater = matId != MAT_HAND && interfaceAt(uv).material == MAT_WATER;
#ifdef KV_OVERWORLD
    if (matId != MAT_HAND) {
        if (isEyeInWater == 1 && !underWater) {
            waterDepth = max(0.05, -worldPos.y);
        } else if (isEyeInWater != 1 && underWater) {
            vec3 frontPos;
            if (surfaceAt(uv, true, frontPos)) waterDepth = max(0.0, frontPos.y - worldPos.y);
        }
    }
#endif

    vec4 ssgi = vec4(0.0);
#ifdef KV_SSGI
    if (matId != MAT_HAND) {
        ssgi = sampleSSGI(uv, length(worldPos), geomNormal, isFoliage(matId));
    }
#endif

    Receiver hit = Receiver(
        worldPos, geomNormal, shadingNormal, albedoAO.rgb, pbr, matId,
        albedoAO.a, reliefVisibility, skyLight, emissionLevel, surfaceInfo.z,
        waterDepth, maskFill, ssgi
    );
    Shading result = shadeSurface(hit, viewDir, false, underWater);
    vec3 color = result.outgoing;

#if KV_DEBUG == 1
    color = albedoAO.rgb * albedoAO.rgb;
#elif KV_DEBUG == 2
    color = 0.5 + 0.5 * shadingNormal;
#elif KV_DEBUG == 3
    color = result.transmittance;
#elif KV_DEBUG == 4
    color = cellFlux(worldPos + 0.48 * geomNormal);
#elif KV_DEBUG == 5
    color = vec3(surfaceInfo.zw, emissionLevel);
#elif KV_DEBUG == 6
    color = pbr.rgb;
#elif KV_DEBUG == 7
    color = vec3(0.03, 0.12, 0.35);
#ifdef VOXY
    if (textureLod(depthtex1, sceneUV(uv), 0.0).r >= 1.0) color = vec3(0.03, 0.87, 0.25);
#endif
#endif

    lit = vec4(color, result.roughness);
    camera = vec4(result.camera, 1.0);
    reflected = vec4(sqrt(result.sharp), result.film);
}
