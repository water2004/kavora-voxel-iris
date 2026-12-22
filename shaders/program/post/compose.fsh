#include "/lib/core/dimensions.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"
#ifdef KV_OVERWORLD
#include "/lib/cloud/resolve.glsl"
#endif

in vec2 uv;
uniform sampler2D colortex0, colortex1, colortex2, colortex3, colortex4, colortex6, colortex8;

#include "/lib/water/optics.glsl"
#include "/lib/post/mist.glsl"

/* RENDERTARGETS: 7 */
layout(location = 0) out vec4 result;

void main() {
    ivec2 px = ivec2(gl_FragCoord.xy);
    vec4 opaque = textureLod(colortex6, sceneUV(uv), 0.0);
    vec3 hdr = opaque.rgb;
#if KV_DEBUG == 0
    hdr = texelFetch(colortex0, px, 0).rgb;
#endif

    vec3 ray = worldRay(uv);
    vec3 frontPos, bottomPos;
    bool hasSurface = surfaceAt(uv, true, frontPos);
    bool hasBottom = surfaceAt(uv, false, bottomPos);
    InterfaceLayer front = interfaceAt(uv);
    vec4 faceMeta = texelFetch(colortex3, px, 0);

    float range = hasSurface ? length(frontPos) : 0.0;
    float tag = hasSurface ? 1.0 : -1.0;

#if KV_DEBUG == 0
    int faceId = unpackSurfaceId(faceMeta);
    bool isHand = faceId == MAT_HAND;
    if (hasSurface && (isHand || faceId == MAT_ENTITY)) tag = 0.5;

    bool hasInterface = hasSurface && front.material != MAT_NONE && !isHand;
    bool isWater = hasInterface && front.material == MAT_WATER;
    bool isPane = hasInterface && !isWater;

#if defined(KV_OVERWORLD) && defined(KV_CLOUDS)
    // Resolve visibility behind a pane before tracing its own reflection.
    // The first segment to the pane will be integrated by cameraMedium.
    if (isPane && isEyeInWater == 0) {
        float cloudDist;
        vec4 layer = resolveCloud(uv, cloudDist);
        vec4 mist = fogAt(uv, range);
        vec3 behind = max(vec3(0.0), layer.rgb - mist.rgb * layer.a) / max(0.001, mist.a);
        hdr = behind + (1.0 - layer.a) * hdr;
    }
#endif

    if (hasInterface) {
        vec4 glass = texelFetch(colortex4, px, 0);
        if (isWater) hdr = opaque.rgb;
        vec3 ifaceNormal = octDecode(front.normal);
        float mediumDepth = hasBottom && dot(bottomPos - frontPos, ray) > 0.0
                         && (!isWater || dot(bottomPos - frontPos, ifaceNormal) < 0.0)
            ? length(bottomPos - frontPos) : 0.0;
        float parallax;
        hdr = interfaceRadiance(hdr, frontPos, ray, ifaceNormal, front.material, front.sky, glass, mediumDepth, parallax);
        tag = isWater ? 2.0 + parallax : 4.0;
    } else if (hasSurface && hasBottom && opaque.a < 0.56 && !isHand) {
        hdr = gloss(hdr, frontPos, ray, faceMeta);
    }

    if (!isHand) {
        float surfaceSky = hasSurface
            ? (hasInterface ? front.sky : textureLod(colortex1, sceneUV(uv), 0.0).w)
            : 1.0;
        hdr = cameraMedium(hdr, ray, hasSurface ? range : fogRange(float(fogSteps)), hasSurface, surfaceSky);
    }

#if defined(KV_OVERWORLD) && defined(KV_CLOUDS)
    if (!isHand && !isPane && isEyeInWater == 0) {
        float cloudDist;
        vec4 cloud = resolveCloud(uv, cloudDist);
        bool hidden = tag == 1.0 && cloud.a > 0.85 && cloudDist * 1.3 < range;
        if (cloudDist > 0.0 && ((!hasSurface && cloud.a > 0.01) || hidden)) {
            float covered = luminance(cloud.rgb);
            float portion = covered / max(0.00001, covered + luminance(hdr) * (1.0 - cloud.a));
            float encodedDist = 4096.0 * portion * cloud.a / max(cloudDist, 1.0);
            if (encodedDist > 0.0005) tag = -1.0 - encodedDist;
        }
        hdr = cloud.rgb + (1.0 - cloud.a) * hdr;
    }
#endif

    vec4 overlay = textureLod(colortex8, sceneUV(uv), 0.0);
    hdr = hdr * (1.0 - saturate(overlay.a)) + overlay.rgb;
#endif

    result = vec4(clamp(hdr, vec3(0.0), vec3(4096.0)), tag);
}
