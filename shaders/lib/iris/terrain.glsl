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
// at_tangent.w   = +1 or -1 flip sign used with cross(tangent, normal) to get the texture +V direction.
in vec4 at_tangent;

int terrain_material() {
    return max(1, int(mc_Entity.x + 0.5));
}

// Capture the undeformed block. Wind moves vertices without moving the
// voxel, the lamp directory entry, or the shadow caster's material.
vec3 terrain_block_center(vec3 camera_relative_vertex) {
    return camera_relative_vertex + at_midBlock.xyz / 64.0;
}
