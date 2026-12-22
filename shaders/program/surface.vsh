#include "/lib/view.glsl"
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat3 normalMatrix;
uniform mat4 textureMatrix = mat4(1.);
#ifdef KV_TERRAIN
uniform vec3 chunkOffset;
#endif
#ifdef KV_ACTOR
uniform int currentRenderedItemId;
#endif
#ifdef KV_TERRAIN
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
#include "/lib/vegetation.glsl"
uniform sampler2D gtexture;
in vec4 mc_Entity;
in vec4 at_midBlock;
in vec2 mc_midTexCoord;
#endif
in vec3 vaPosition;
in vec2 vaUV0;
in ivec2 vaUV2;
in vec4 vaColor;
in vec3 vaNormal;
#if defined(KV_TERRAIN) || defined(KV_ACTOR)
in vec4 at_tangent;
#endif
out vec2 tex;
out vec2 lm;
out vec4 vertexColor;
out vec3 faceNormal, player;
out vec4 tangent;
flat out vec2 mid, halfTile;
flat out int material;
flat out float emission;
flat out float maskFill;
void main() {
#ifdef KV_TERRAIN
    vec3 modelPos = vaPosition + chunkOffset;
#else
    vec3 modelPos = vaPosition;
#endif
    vec4 view = modelViewMatrix * vec4(modelPos, 1.);
    player = (gbufferModelViewInverse * view).xyz;
    tex = (textureMatrix * vec4(vaUV0, 0., 1.)).xy;
    lm = clamp(vec2(vaUV2) / 240., 0., 1.);
    vertexColor = vaColor;
    mat3 basis = mat3(gbufferModelViewInverse) * normalMatrix;
    faceNormal = safeUnit(basis * vaNormal);
    tangent = vec4(0.);
#if defined(KV_TERRAIN) || defined(KV_ACTOR)
    tangent = vec4(safeUnit(basis * at_tangent.xyz), at_tangent.w);
#endif
    material = 1;
    mid = vec2(0.); halfTile = vec2(0.);
    emission = 0.;
    maskFill = 0.;
#ifdef KV_TERRAIN
    material = max(1, int(mc_Entity.x + .5));
    float level = opticalLevel(material, at_midBlock.w);
    emission = level / 15.;
    // Visible geometry can extend beyond the shadow frustum.
    if (level > .5) {
        vec3 center = player + at_midBlock.xyz / 64. + cameraPositionFract;
        maskFill = requestMask(mc_midTexCoord, tex);
        vec3 paint = useSpriteColour(material) ? lampPaint(gtexture, mc_midTexCoord, tex, vertexColor.rgb) : vec3(0.);
        recordLamp(cameraPositionInt + ivec3(floor(center)), material, uint(round(level)), paint);
    }
    mid = mc_midTexCoord; halfTile = abs(tex - mid);
    if (isFoliage(material)) {
        player.xz += windOffset(player, material, at_midBlock.y, lm.y);
        view = gbufferModelView * vec4(player, 1.);
    }
#elif defined(KV_ACTOR)
    material = 16;
    if (currentRenderedItemId == 80) emission = 1.;
#elif defined(KV_HAND)
    material = 32;
#endif
    gl_Position = sceneClip(projectionMatrix * view);
}
