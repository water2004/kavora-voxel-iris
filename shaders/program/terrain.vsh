#include "/lib/surface_vertex.glsl"
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
#include "/lib/vegetation.glsl"

// Iris uses vaPosition + chunkOffset to get the vertex's camera-relative position (world axes, origin at camera),
// which modelViewMatrix then rotates into camera space.
// chunkOffset is (chunkOrigin - cameraPosition), pre-subtracted on CPU in double precision to avoid float jitter.
// vaPosition is the vertex position inside the 16x16x16 chunk section, normally in [0, 16] per axis.
uniform vec3 chunkOffset;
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
// Together with vaUV0 at the corner, abs(texture_uv - mc_midTexCoord) gives the sprite's half-size in atlas UV.
in vec2 mc_midTexCoord;
// Per-vertex texture tangent in model space (provided by Iris):
// at_tangent.xyz = direction of texture +U in model space.
// at_tangent.w   = +1 or -1 flip sign used with cross(normal, tangent) to get the texture +V direction.
in vec4 at_tangent;

void main() {
    mat3 normal_to_world_axes;
    vec4 camera_space_pos = init_surface_vertex(vaPosition + chunkOffset, normal_to_world_axes);
    texture_right_dir_and_flip = vec4(safeUnit(normal_to_world_axes * at_tangent.xyz), at_tangent.w);

    material_id = max(1, int(mc_Entity.x + 0.5));
    float light_level = opticalLevel(material_id, at_midBlock.w);
    glow_strength = light_level / 15.0;

    // Visible geometry can extend beyond the shadow frustum.
    if (light_level > 0.5) {
        vec3 block_center_grid_pos = pos_relative_to_camera + at_midBlock.xyz / 64.0 + cameraPositionFract;
        glowing_area_ratio_of_texture = requestMask(mc_midTexCoord, texture_uv);
        vec3 light_color_from_texture = useSpriteColour(material_id)
            ? lampPaint(gtexture, mc_midTexCoord, texture_uv, vertex_color.rgb)
            : vec3(0.0);
        recordLamp(cameraPositionInt + ivec3(floor(block_center_grid_pos)), material_id, uint(round(light_level)), light_color_from_texture);
    }

    block_texture_center_uv = mc_midTexCoord;
    block_texture_half_size_uv = abs(texture_uv - block_texture_center_uv);

    if (isFoliage(material_id)) {
        pos_relative_to_camera.xz += windOffset(pos_relative_to_camera, material_id, at_midBlock.y, block_and_sky_light.y);
        camera_space_pos = gbufferModelView * vec4(pos_relative_to_camera, 1.0);
    }

    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}
