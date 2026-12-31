#include "/lib/surface/emitter_material.glsl"
#include "/lib/world/regional_lamps.glsl"
#include "/lib/world/face_material.glsl"

// Terrain and shadow vertices may request the same sprite concurrently.
// The next frame inspects newly claimed rectangles. Until then a filament
// keeps its authored emission without area compensation.
uvec2 request_emission_mask(uvec2 rect) {
    if (any(equal(rect, uvec2(0u)))) return uvec2(0u);
    uint first = sprite_bucket(rect, emission_mask_capacity);
    for (uint slot_index = 0u; slot_index < mask_probe_limit; slot_index++) {
        uint slot = (first + slot_index) & (emission_mask_capacity - 1u);
        uvec4 entry = emission_masks[slot];
        if (entry.xy == rect) return entry.zw;
        if (entry.x != 0u && entry.x != rect.x) continue;
        uint previous_x = atomicCompSwap(emission_masks[slot].x, 0u, rect.x);
        if (previous_x != 0u && previous_x != rect.x) continue;
        uint previous_y = atomicCompSwap(emission_masks[slot].y, 0u, rect.y);
        if (previous_y == 0u || previous_y == rect.y) return uvec2(0u);
    }
    return uvec2(0u);
}

// Sample inside the face, at a level no coarser than its shorter side.
// Only unmapped emitters need atlas colour in the regional directory.
vec3 sample_lamp_color(sampler2D atlas, vec2 sprite_center, vec2 vertex_uv, vec3 tint) {
    vec2 sprite_texels = 2.0 * abs(sprite_center - vertex_uv) * textureSize(atlas, 0);
    float short_side = max(1.0, min(sprite_texels.x, sprite_texels.y));
    float lod = clamp(floor(log2(short_side)) - 1.0, 0.0, float(textureQueryLevels(atlas) - 1));
    vec2 uv_radius = 0.5 * abs(sprite_center - vertex_uv);
    vec4 weighted_color = vec4(0.0);
    for (int sample_index = 0; sample_index < 4; sample_index++) {
        vec4 sample_color = textureLod(
            atlas, sprite_center + uv_radius * (2.0 * vec2(sample_index & 1, sample_index >> 1) - 1.0), lod);
        weighted_color += vec4(sample_color.rgb, 1.0) * sample_color.a;
    }
    return weighted_color.rgb / max(weighted_color.a, 1e-5) * tint;
}

void record_regional_lamp(ivec3 block, int block_class, uint model, uint level, vec3 sprite_color) {
    int material_id = block_material(block_class);
    if (!indexed_lamp(material_id, level > 0u)) return;
    ivec3 section_offset = (block >> section_shift) - regional_section_origin();
    if (!resident(section_offset, regional_extent)) return;
    int page = regional_section_index(section_offset);
    int brick_offset = brick_bit_index((block >> brick_shift) & (section_brick_edge - 1));
    if (default_emission_mask(material_id) > 0.0)
        atomicOr(glow_lamp_bricks[page][brick_offset >> 5], 1u << (brick_offset & 31));
    else
        atomicOr(vanilla_lamp_bricks[page][brick_offset >> 5], 1u << (brick_offset & 31));
    int brick_index = regional_brick_index(page, brick_offset);
    uint slot = regional_brick_address(brick_index);
    int cell_bit = brick_bit_index(block & (brick_edge - 1));
    atomicOr(directory[slot + 1u + uint(cell_bit >> 5)], 1u << (cell_bit & 31));
    uint hash = lamp_lookup_key(brick_index, cell_bit);
    uint lamp_slot = lamp_slot_index(hash);
    uint lamp_code = encode_lamp(block_class, level, sprite_color);
    atomicMax(directory[slot], lamp_code);
    uint tag = hash >> lamp_slot_bits;
    uint previous = atomicMax(directory[lamp_slot], (lamp_code << 8u) | tag);
    // Mark collisions regardless of which emitter won the color comparison.
    if (previous != 0u && (previous & 255u) != tag) model = shared_model_slot;
    atomicOr(directory[lamp_model_base + lamp_slot], model);
}

struct CapturedLamp {
    float level;  // Block light units (0..15), before normalizing for shading.
    float mask_coverage;
    bool varying_mask;
    vec3 sprite_color;
    bool uses_sprite_color;
};

// Visible terrain can extend beyond the shadow frustum. Both streams
// publish the same block key and share the same sprite sampling policy.
CapturedLamp capture_lamp(int block_class, uint model, float vanilla_level, vec3 block_center, sampler2D atlas,
                          vec2 sprite_center, vec2 vertex_uv, vec3 tint) {
    int material_id = block_material(block_class);
    float level = emitted_light_level(material_id, vanilla_level);
    CapturedLamp lamp = CapturedLamp(level, 0.0, false, vec3(0.0), false);
    if (level <= 0.5) return lamp;

    uvec2 rect = sprite_rectangle(sprite_center, 2.0 * abs(sprite_center - vertex_uv));
    EmissionProfile profile = unpack_emission_profile(request_emission_mask(rect));
    lamp.mask_coverage = profile.coverage;
    lamp.varying_mask = profile.varying_mask;
    lamp.uses_sprite_color = uses_sprite_tint(material_id);
    if (lamp.uses_sprite_color) {
        // A dark casing must not tint a painted filament. Keep authored
        // material palettes and the game's light level independent.
        vec3 paint = profile.paint;
        lamp.sprite_color = peak(paint) > 0.0 ? paint * tint
                                             : sample_lamp_color(atlas, sprite_center, vertex_uv, tint);
    }
    ivec3 block = cameraPositionInt + ivec3(floor(block_center + cameraPositionFract));
    record_regional_lamp(block, block_class, model, uint(round(level)), lamp.sprite_color);
    return lamp;
}
