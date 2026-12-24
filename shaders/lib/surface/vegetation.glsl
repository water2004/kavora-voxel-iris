// Computes horizontal XZ wind sway offset (in blocks) for leaves, grass, and flowers.
// Both the main camera pass and shadow pass call this so plant shadows sway in sync with the mesh.
// mid_block_y = at_midBlock.y (in 1/64-block units); upper vertices of grass have smaller mid_block_y and sway more.
vec2 windOffset(vec3 pos_relative_to_camera, int material_id, float mid_block_y, float sky_light) {
    vec3 world_pos = cameraPosition + pos_relative_to_camera;
    // Opposite faces can have different sky light at the very same corner.
    // Keep leaf displacement continuous there or the canopy opens at seams.
    float height_flex = material_id == MAT_LEAVES ? 0.3 : sky_light * smoothstep(0.0, 0.9, 0.5 - mid_block_y / 64.0);
    vec2 wave_xz = vec2(sin(world_pos.x * 0.51 + world_pos.z * 0.27 + frameTimeCounter * 2.1),
                        cos(world_pos.z * 0.51 + frameTimeCounter * 1.46));
    return wave_xz * height_flex * (0.026 + 0.042 * rainStrength) * KV_WAVING;
}
