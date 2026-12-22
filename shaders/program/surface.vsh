#include "/lib/view.glsl"
// Transforms vertices from model space to camera space (provided by Iris).
// Camera sits at the origin, looking down -Z, with +Y up and +X right.
uniform mat4 modelViewMatrix;
// Transforms camera space to clip space (x, y, z, w) for 2D projection (provided by Iris).
// Maps xy onto a virtual screen at z = -1 (normalized to [-1, 1] by FOV & aspect), remaps depth z along [near, far] spaced uniformly in 1/d to [-1, 1], and stores distance d = -view.z in w for hardware clipping and perspective divide (xyz / w).
uniform mat4 projectionMatrix;
// Transforms normal/tangent vectors from model space to camera space (provided by Iris).
uniform mat3 normalMatrix;
// vaUV0 = (u, v) is the texture coordinate of the vertex (0..1), provided by Iris.
// Some animations need to shift, scale, or rotate the texture without rebuilding vertex data;
// tex = (textureMatrix * vec4(vaUV0, 0., 1.)).xy gives the final UV for sampling (defaults to identity).
uniform mat4 textureMatrix = mat4(1.0);
#ifdef KV_TERRAIN
// Iris uses vaPosition + chunkOffset to get the vertex's camera-relative position (world axes, origin at camera),
// which modelViewMatrix then rotates into camera space.
// chunkOffset is (chunkOrigin - cameraPosition), pre-subtracted on CPU in double precision to avoid float jitter.
// vaPosition is the vertex position inside the 16x16x16 chunk section, normally in [0, 16] per axis.
uniform vec3 chunkOffset;
#endif
#ifdef KV_ACTOR
// Item/armor-trim ID from item.properties for the currently drawn entity item (-1 if unmapped), provided by Iris.
uniform int currentRenderedItemId;
#endif
#ifdef KV_TERRAIN
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
#include "/lib/vegetation.glsl"
// The bound 2D texture for this draw call (provided by Iris).
// For terrain, MC packs all block sprites into one large texture atlas so the whole chunk can draw with one texture.
uniform sampler2D gtexture;
// Block material ID from block.properties stored in mc_Entity.x (-1 if unmapped), provided per vertex by Iris.
in vec4 mc_Entity;
// Per-vertex block info provided by Iris because a vertex only sees itself, not the whole block:
// at_midBlock.xyz = offset from this vertex to the block's center, in 1/64-block units (divide by 64 to get blocks).
// at_midBlock.w   = vanilla block light emission level (0..15).
in vec4 at_midBlock;
// Center UV of this face's sprite inside the gtexture atlas, provided per vertex by Iris.
// Together with vaUV0 at the corner, abs(tex - mc_midTexCoord) gives the sprite's half-size in atlas UV.
in vec2 mc_midTexCoord;
#endif
// Per-vertex local position (provided by Iris).
// For terrain: position inside the 16x16x16 chunk section, normally in [0, 16] per axis.
// For entities/hand: local model position.
in vec3 vaPosition;
// Per-vertex primary texture coordinate (u, v) in [0, 1] (provided by Iris).
in vec2 vaUV0;
// Per-vertex vanilla light levels (block_light * 16, sky_light * 16), integer range 0..240 (provided by Iris).
in ivec2 vaUV2;
// Per-vertex RGBA tint color in [0, 1] (provided by Iris).
// Carries biome tint (e.g. grass/leaves/water) and vanilla corner ambient occlusion; pure white (1, 1, 1) when untinted.
in vec4 vaColor;
// Per-vertex face normal in model space, perpendicular to the face (provided by Iris).
in vec3 vaNormal;
#if defined(KV_TERRAIN) || defined(KV_ACTOR)
// Per-vertex texture tangent in model space (provided by Iris):
// at_tangent.xyz = direction of texture +U in model space.
// at_tangent.w   = +1 or -1 flip sign used with cross(normal, tangent) to get the texture +V direction.
in vec4 at_tangent;
#endif
// Interpolated outputs passed to surface.fsh (blended across pixels inside each triangle).
out vec2 texture_uv;
out vec2 block_and_sky_light;
out vec4 vertex_color;
out vec3 face_normal, pos_relative_to_camera;
out vec4 texture_right_dir_and_flip;
// Flat outputs passed to surface.fsh (constant across the whole face, no interpolation).
flat out vec2 block_texture_center_uv, block_texture_half_size_uv;
flat out int material_id;
flat out float glow_strength;
flat out float glowing_area_ratio_of_texture;
void main() {
#ifdef KV_TERRAIN
    vec3 local_pos = vaPosition + chunkOffset;
#else
    vec3 local_pos = vaPosition;
#endif
    vec4 camera_space_pos = modelViewMatrix * vec4(local_pos, 1.0);
    pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    texture_uv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    block_and_sky_light = clamp(vec2(vaUV2) / 240.0, 0.0, 1.0);
    vertex_color = vaColor;
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    face_normal = safeUnit(normal_to_world_axes * vaNormal);
    texture_right_dir_and_flip = vec4(0.0);
#if defined(KV_TERRAIN) || defined(KV_ACTOR)
    texture_right_dir_and_flip = vec4(safeUnit(normal_to_world_axes * at_tangent.xyz), at_tangent.w);
#endif
    material_id = 1;
    block_texture_center_uv = vec2(0.0); block_texture_half_size_uv = vec2(0.0);
    glow_strength = 0.0;
    glowing_area_ratio_of_texture = 0.0;
#ifdef KV_TERRAIN
    material_id = max(1, int(mc_Entity.x + 0.5));
    float light_level = opticalLevel(material_id, at_midBlock.w);
    glow_strength = light_level / 15.0;
    // Visible geometry can extend beyond the shadow frustum.
    if (light_level > 0.5) {
        vec3 block_center_grid_pos = pos_relative_to_camera + at_midBlock.xyz / 64.0 + cameraPositionFract;
        glowing_area_ratio_of_texture = requestMask(mc_midTexCoord, texture_uv);
        vec3 light_color_from_texture = useSpriteColour(material_id) ? lampPaint(gtexture, mc_midTexCoord, texture_uv, vertex_color.rgb) : vec3(0.0);
        recordLamp(cameraPositionInt + ivec3(floor(block_center_grid_pos)), material_id, uint(round(light_level)), light_color_from_texture);
    }
    block_texture_center_uv = mc_midTexCoord; block_texture_half_size_uv = abs(texture_uv - block_texture_center_uv);
    if (isFoliage(material_id)) {
        pos_relative_to_camera.xz += windOffset(pos_relative_to_camera, material_id, at_midBlock.y, block_and_sky_light.y);
        camera_space_pos = gbufferModelView * vec4(pos_relative_to_camera, 1.0);
    }
#elif defined(KV_ACTOR)
    material_id = 16;
    if (currentRenderedItemId == 80) glow_strength = 1.0;
#elif defined(KV_HAND)
    material_id = 32;
#endif
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
