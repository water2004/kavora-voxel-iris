#include "/lib/world/directory.glsl"

float requestMask(vec2 sprite_center, vec2 uv) {
    uvec2 rect = uvec2(packUnorm2x16(sprite_center), packUnorm2x16(2.0 * abs(sprite_center - uv)));
    if (any(equal(rect, uvec2(0u)))) return 0.0;
    uint first = maskSlot(rect);
    for (uint slot_index = 0u; slot_index < 8u; slot_index++) {
        uint slot = (first + slot_index) & (maskCount - 1u);
        uvec4 entry = spriteMasks[slot];
        if (entry.xy == rect) return uintBitsToFloat(entry.w);
        if (entry.x != 0u && entry.x != rect.x) continue;
        uint previous_x = atomicCompSwap(spriteMasks[slot].x, 0u, rect.x);
        if (previous_x != 0u && previous_x != rect.x) continue;
        uint previous_y = atomicCompSwap(spriteMasks[slot].y, 0u, rect.y);
        if (previous_y == 0u || previous_y == rect.y) return 0.0;
    }
    return 0.0;
}

// Sample inside the face, at a level no coarser than its shorter side.
// Only unmapped emitters need atlas colour in the regional directory.
vec3 lampPaint(sampler2D atlas, vec2 sprite_center, vec2 uv, vec3 tint) {
    vec2 span = 2.0 * abs(sprite_center - uv) * textureSize(atlas, 0);
    float lod = clamp(floor(log2(max(1.0, min(span.x, span.y)))) - 1.0, 0.0, float(textureQueryLevels(atlas) - 1));
    vec2 uv_radius = 0.5 * abs(sprite_center - uv);
    vec4 sum = vec4(0.0);
    for (int sample_index = 0; sample_index < 4; sample_index++) {
        vec4 sample_color = textureLod(
            atlas, sprite_center + uv_radius * (2.0 * vec2(sample_index & 1, sample_index >> 1) - 1.0), lod);
        sum += vec4(sample_color.rgb, 1.0) * sample_color.a;
    }
    return sum.rgb / max(sum.a, 1e-5) * tint;
}

void recordLamp(ivec3 block, int block_class, uint model, uint level, vec3 sprite_color) {
    int material_id = block_material(block_class);
    if (!indexed_lamp(material_id, float(level))) return;
    ivec3 section_offset = (block >> 4) - sectionOrigin();
    if (!resident(section_offset, sections)) return;
    int page = sectionIndex(section_offset);
    int brick_offset = brick_bit_index((block >> 2) & 3);
    if (defaultMask(material_id) > 0.0)
        atomicOr(extraBricks[page][brick_offset >> 5], 1u << (brick_offset & 31));
    else
        atomicOr(vanillaBricks[page][brick_offset >> 5], 1u << (brick_offset & 31));
    int brick_index = page * 64 + brick_offset;
    uint slot = regionalSlot(brick_index);
    int index = brick_bit_index(block & 3);
    if (index < 32)
        atomicOr(directory[slot + 1u], 1u << index);
    else
        atomicOr(directory[slot + 2u], 1u << (index - 32));
    uint hash = lampHash(lampTag(brick_index, index));
    uint lamp_code = encode_lamp(block_class, level, sprite_color);
    atomicMax(directory[slot], lamp_code);
    uint tag = hash >> 18u;
    uint previous = atomicMax(directory[tagSlot(hash)], (lamp_code << 8u) | tag);
    // Mark collisions regardless of which emitter won the color comparison.
    if (previous != 0u && (previous & 255u) != tag) model = shared_model_slot;
    atomicOr(directory[lampModelBase + tagSlot(hash)], model);
}

struct CapturedLamp {
    float level;
    float mask_coverage;
    vec3 sprite_color;
    bool uses_sprite_color;
};

// Visible terrain can extend beyond the shadow frustum. Both streams
// publish the same block key and share the same sprite sampling policy.
CapturedLamp capture_lamp(int block_class, uint model, float vanilla_level, vec3 block_center, sampler2D atlas,
                          vec2 sprite_center, vec2 vertex_uv, vec3 tint) {
    int material_id = block_material(block_class);
    float level = opticalLevel(material_id, vanilla_level);
    CapturedLamp lamp = CapturedLamp(level, 0.0, vec3(0.0), false);
    if (level <= 0.5) return lamp;

    lamp.mask_coverage = requestMask(sprite_center, vertex_uv);
    lamp.uses_sprite_color = useSpriteColour(material_id);
    if (lamp.uses_sprite_color) lamp.sprite_color = lampPaint(atlas, sprite_center, vertex_uv, tint);
    ivec3 block = cameraPositionInt + ivec3(floor(block_center + cameraPositionFract));
    recordLamp(block, block_class, model, uint(round(level)), lamp.sprite_color);
    return lamp;
}
