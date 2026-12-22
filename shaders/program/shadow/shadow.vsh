// Iris uses the base shadow program even for position-only draws.
// Only solid, cutout and water carry the block data needed for capture.
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix = mat4(1.0);
in vec3 vaPosition;
in vec2 vaUV0;
in vec4 vaColor;
#ifdef KV_TERRAIN
uniform vec3 chunkOffset;
uniform mat3 normalMatrix;
uniform mat4 shadowModelViewInverse;
uniform sampler2D gtexture;
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
#include "/lib/surface/vegetation.glsl"
in ivec2 vaUV2;
in vec3 vaNormal;
in vec4 at_midBlock;
in vec4 at_tangent;
#include "/lib/light/capture.glsl"
in vec2 mc_midTexCoord;
in vec4 mc_Entity;
layout(r32ui) uniform uimage3D sceneOut, shapeOut;
#endif
out vec2 tex;
out vec4 vertexColor;
flat out int material;
void main() {
#ifdef KV_TERRAIN
    vec3 modelPos = vaPosition + chunkOffset;
#else
    vec3 modelPos = vaPosition;
#endif
    vec4 pos = modelViewMatrix * vec4(modelPos, 1.0);
    gl_Position = projectionMatrix * pos;
    tex = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vertexColor = vaColor;
    material = 0;
#ifdef KV_TERRAIN
    vertexColor.a = 1.0; // Terrain alpha carries vertex AO, never opacity.
    material = max(1, int(mc_Entity.x + 0.5));
    vec3 player = (shadowModelViewInverse * pos).xyz;
    vec3 center = player + at_midBlock.xyz / 64.0;
    if (isFoliage(material)) {
        float sky = clamp(float(vaUV2.y) / 240.0, 0.0, 1.0);
        vec2 wind = windOffset(player, material, at_midBlock.y, sky);
        pos.xyz += transpose(mat3(shadowModelViewInverse)) * vec3(wind.x, 0.0, wind.y);
        gl_Position = projectionMatrix * pos;
    }
    float level = opticalLevel(material, at_midBlock.w);
    bool readPaint = level > 0.5 && useSpriteColour(material);
    vec3 paint = readPaint ? lampPaint(gtexture, mc_midTexCoord, tex, vertexColor.rgb) : vec3(0.0);
    if (level > 0.5) {
        requestMask(mc_midTexCoord, tex);
        recordLamp(cameraPositionInt + ivec3(floor(center + cameraPositionFract)), material, uint(round(level)), paint);
    }
    ivec3 size = imageSize(sceneOut);
    ivec3 cell = ivec3(floor(cellSpace(center)));
    if (resident(cell, size)) {
        // Publish once from the low UV corner. A water face must not
        // replace the cutout carried by a waterlogged plant.
        if (material != MAT_WATER && all(lessThan(tex, mc_midTexCoord))) {
            mat3 basis = mat3(shadowModelViewInverse) * normalMatrix;
            recordFace(cell, basis * vaNormal, basis * at_tangent.xyz, at_tangent.w, mc_midTexCoord, 2.0 * (mc_midTexCoord - tex), vertexColor.rgb);
        }
        vec3 c = readPaint ? paint : textureLod(gtexture, mc_midTexCoord, 2.0).rgb * vertexColor.rgb;
        // The shadow stream supplies actual model endpoints, including modded
        // meshes. Keep the occupied coordinates on each axis and an estimate
        // of adjacent sky light when no Java block model is available.
        ivec3 q = ivec3(clamp(round(4.0 - at_midBlock.xyz * 0.125), 0.0, 8.0));
        uint sky = uint(clamp(round((float(vaUV2.y) + 8.0) / 64.0), 0.0, 4.0));
        uint axes = (1u << q.x) | (1u << (9 + q.y)) | (1u << (18 + q.z));
        imageAtomicOr(shapeOut, cell, axes | (1u << (27u + sky)));
        imageAtomicMax(sceneOut, cell, encodeCell(material, level, c));
    }
#endif
    float stretch = 0.16 + 0.84 * length(gl_Position.xy);
    gl_Position.xy /= stretch;
    gl_Position.z *= 0.35;
}
