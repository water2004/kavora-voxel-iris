#include "/lib/view.glsl"
uniform sampler2D gtexture;
uniform sampler2D normals, specular;
uniform float alphaTestRef;
uniform vec4 entityColor;

in vec2 tex, lm;
in vec4 vertexColor;
in vec3 faceNormal, player;
in vec4 tangent;
flat in vec2 mid, halfTile;
flat in int material;
flat in float emission;
flat in float maskFill;

#if (defined(KV_ACTOR) || defined(KV_HAND)) && defined(IRIS_INLINE_GLINT)
#include "/lib/glint.glsl"
#define KV_INLINE
#endif

#ifdef KV_TRANSPARENT
#include "/lib/interface.glsl"
#ifdef KV_INLINE
/* RENDERTARGETS: 4,5,8 */
layout(location = 2) out vec4 glintLayer;
#else
/* RENDERTARGETS: 4,5 */
#endif
layout(location = 0) out vec4 front;
layout(location = 1) out vec4 interfaceData;
#else
#ifdef KV_INLINE
/* RENDERTARGETS: 0,1,2,3,8 */
layout(location = 4) out vec4 glintLayer;
#else
/* RENDERTARGETS: 0,1,2,3 */
#endif
layout(location = 0) out vec4 base;
layout(location = 1) out vec4 surface;
layout(location = 2) out vec4 spec;
layout(location = 3) out vec4 attributes;
#endif

#include "/lib/relief.glsl"

void main() {
    vec3 geomNormal = length(faceNormal) > .1
        ? normalize(faceNormal)
        : safeUnit(cross(dFdx(player), dFdy(player)));
    if (dot(geomNormal, player) > 0.) geomNormal = -geomNormal;

    vec3 tangentDir = safeUnit(tangent.xyz - dot(tangent.xyz, geomNormal) * geomNormal);
    // Iris encodes the sign relative to T cross N, with V increasing down the sprite.
    mat3 tbn = mat3(tangentDir, safeUnit(cross(tangentDir, geomNormal)) * sign(tangent.w), geomNormal);

    vec2 dx = dFdx(tex);
    vec2 dy = dFdy(tex);
#ifdef KV_UPSCALE
    // Keep the source texture footprint tied to the resolved pixel grid.
    dx *= sceneScale().x;
    dy *= sceneScale().y;
#endif

    vec3 reliefSide;
    float reliefVisibility, pomDist;
    vec2 displacedUV = relief(tex, tbn, dx, dy, reliefSide, reliefVisibility, pomDist);

    vec4 albedo = textureGrad(gtexture, displacedUV, dx, dy);
#ifdef KV_TERRAIN
    albedo.rgb *= vertexColor.rgb;
#else
    albedo *= vertexColor;
#endif

#ifdef KV_INLINE
    glintLayer = vec4(inlineGlint(), 0.);
#endif
#if defined(KV_ACTOR) || defined(KV_HAND)
    albedo.rgb = mix(albedo.rgb, entityColor.rgb, entityColor.a);
#endif

#ifdef KV_TRANSPARENT
    if (albedo.a < .001 && material != MAT_WATER) discard;
    front = albedo;
    interfaceData = packInterface(octEncode(geomNormal), uint(material), lm.y, false);
#else
    if (albedo.a < max(.01, alphaTestRef)) discard;

    vec4 normalMap = textureGrad(normals, displacedUV, dx, dy);
    // Metal IDs and emission sentinels must survive sampler filtering.
    vec2 specSize = vec2(textureSize(specular, 0));
    float footprint = max(length(dx * specSize), length(dy * specSize));
    int lod = clamp(int(round(log2(max(footprint, 1.)))), 0, textureQueryLevels(specular) - 1);
    ivec2 specDim = textureSize(specular, lod);
    vec4 pbr = texelFetch(specular, clamp(ivec2(displacedUV * specDim), ivec2(0), specDim - 1), lod);

    vec3 shadingNormal = geomNormal;
    float ao = 1.;
    vec2 normalXY = (normalMap.xy * 255. - 128.) / 127.;
    if (dot(tangentDir, tangentDir) > .5 && dot(normalXY, normalXY) < 1.04) {
        normalXY *= KV_NORMAL;
        shadingNormal = safeUnit(tbn * vec3(normalXY, sqrt(max(.001, 1. - dot(normalXY, normalXY)))));
        ao = normalMap.b;
    }
    if (dot(reliefSide, reliefSide) > 0.) {
        shadingNormal = safeUnit(mix(shadingNormal, reliefSide, KV_PARALLAX_SIDE));
    }
#ifdef KV_TERRAIN
    ao *= vertexColor.a;
#endif

    base = vec4(albedo.rgb, ao);
    surface = vec4(octEncode(shadingNormal), lm);
    spec = pbr;
    attributes = vec4(
        octEncode(geomNormal),
        packFaceMeta(material, pomDist),
        packSourceMeta(emission, reliefVisibility, maskFill)
    );
#endif
}
