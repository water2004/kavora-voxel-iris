// Add the camera-relative section offset before rotating into view.
// This keeps the fractional camera position even far from the world origin.
uniform vec3 chunkOffset;
uniform sampler2D gtexture; // Block atlas for this draw

in vec4 mc_Entity;   // x holds the block.properties mapping, or -1 if unmapped.
in vec4 at_midBlock; // xyz points to the block center in 1/64 blocks. w is light level (0..15).
// The midpoint and one corner give the sprite extent, even for cropped faces.
in vec2 mc_midTexCoord;

int terrain_block_class() {
    return terrain_class(int(mc_Entity.x + 0.5));
}

// Capture the undeformed block. Wind moves vertices without moving the
// voxel, the lamp directory entry, or the shadow caster's material.
vec3 terrain_block_center(vec3 camera_relative_vertex) {
    return camera_relative_vertex + at_midBlock.xyz / 64.0;
}
