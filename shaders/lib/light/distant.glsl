#ifndef KV_DISTANT_LAMPS
#define KV_DISTANT_LAMPS
#include "/lib/light/lamp_geometry.glsl"

float regional_coverage(vec3 eye_offset) {
    return (1.0 - smoothstep(192.0, 224.0, max(abs(eye_offset.x), abs(eye_offset.z))))
           * (1.0 - smoothstep(76.0, 104.0, abs(eye_offset.y)));
}

// Extra emissive materials have no vanilla lightmap signal. Only the
// vanilla sources fade with block light.
struct RegionalLighting {
    vec3 vanilla;
    vec3 extra;
    float strongest_level;
};

void add_regional_lamp(RegionalLamp source, vec3 to_cell, vec3 normal, float normal_extent,
                       float block_light, float crowding, inout RegionalLighting lighting) {
    int material_id = block_material(source.block_class);
    // Vanilla propagates the maximum, not the sum. Even a light below a
    // floor can explain its lightmap without illuminating the upper face.
    bool extra = defaultMask(material_id) > 0.0;
    float predicted = nativeLevel(material_id, source.level) - dot(abs(to_cell), vec3(1.0));
    if (!extra) lighting.strongest_level = max(lighting.strongest_level, predicted);

    // Every emitting part is inside its cell. Reject the whole cell only
    // after accounting for the lightmap, including lights behind a wall.
    if (dot(normal, to_cell) < -normal_extent) return;
    if (extra) {
        vec3 gap = max(abs(to_cell) - 0.5, vec3(0.0));
        if (dot(gap, gap) >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS) return;
    }

    // An unexpectedly low level suggests a detour around a blocker.
    // A stronger, unrelated source gives no evidence of a clear path.
    float observed = 15.0 * block_light;
    float visibility = 1.0 - smoothstep(1.0, 3.0, predicted - observed);
    if (!extra) {
        float share = saturate(predicted / max(observed, 1.0));
        visibility *= share * share;
    }
    if (visibility <= 0.0) return;
    vec3 color = useSpriteColour(material_id) ? spriteTint(source.tint) : lampFlux(material_id);
    BlockLamp lamp = block_lamp(source.block_class, source.model, source.level / 15.0, color);
    while (lamp.parts != 0u) {
        LampGeometry shape = take_lamp_part(lamp);
        vec3 to_light = to_cell + (shape.center - 0.5);
        float distance_squared = dot(to_light, to_light);
        float facing = dot(normal, to_light);
        if (facing <= 0.0 || (extra && distance_squared >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS)) continue;
        float cosine = facing * inversesqrt(max(0.0001, distance_squared));
        float intensity = lamp_intensity(lamp.level, distance_squared, shape.radius);
        vec3 contribution = lamp.tint * (cosine * crowding * intensity) * visibility;
        if (extra)
            lighting.extra += contribution * near_lamp_weight(distance_squared);
        else
            lighting.vanilla += contribution;
    }
}

// A section has 4 x 4 x 4 bricks. Intersect each light class with its
// support before walking the sparse bits. Keep the exact sphere test
// for bricks in the corners of the box and for mixed light classes.
uvec2 section_support(vec3 section_offset, float radius) {
    vec3 center = -section_offset;
    if (any(greaterThanEqual(abs(center - 8.0), vec3(8.0 + radius)))) return uvec2(0u);
    ivec3 first = max(ivec3(0), ivec3(floor((center - radius) * 0.25)));
    ivec3 last = min(ivec3(3), ivec3(floor((center + radius) * 0.25)));
    return brick_box(first, last);
}

void gather_section_lights(int page, vec3 section_offset, ivec3 owner_in_section, vec3 normal,
                           float radius, float block_light, inout RegionalLighting lighting) {
    uvec2 vanilla = block_light > 0.0 ? vanillaBricks[page] : uvec2(0);
    uvec2 extra = extraBricks[page];
    if ((vanilla.x | vanilla.y | extra.x | extra.y) == 0u) return;
    uvec2 bricks = (vanilla & section_support(section_offset, radius))
                   | (extra & section_support(section_offset, NEAR_LAMP_RADIUS));
    float radius_squared = radius * radius;
    float normal_extent = 0.5 * dot(abs(normal), vec3(1.0));
    while ((bricks.x | bricks.y) != 0u) {
        int brick_index = take_first_bit(bricks);
        ivec3 brick = brick_offset_from_bit(brick_index);
        vec3 brick_offset = section_offset + vec3(brick * 4);
        vec3 to_bounds = max(abs(brick_offset + 2.0) - 2.0, vec3(0.0));
        float min_distance_squared = dot(to_bounds, to_bounds);
        if (min_distance_squared >= radius_squared) continue;

        bool has_vanilla = (vanilla[brick_index >> 5] & (1u << (brick_index & 31))) != 0u;
        bool outside_extra = min_distance_squared >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;
        if (!has_vanilla && outside_extra) continue;

        int region_brick = page * 64 + brick_index;
        LampBrick lamps = loadLampBrick(region_brick);
        uvec2 cells = lamps.cells;
        int source_count = bitCount(cells.x) + bitCount(cells.y);

        // Count the owner's light for crowding and the lightmap, but never
        // add its emission to itself. Only its own brick can contain it.
        if ((owner_in_section >> 2) == brick) {
            int owner_index = brick_bit_index(owner_in_section & 3);
            uint bit = 1u << (owner_index & 31);
            if ((cells[owner_index >> 5] & bit) != 0u) lighting.strongest_level = 15.0;
            cells[owner_index >> 5] &= ~bit;
        }

        // Block light loses one level per Manhattan step between cell
        // centers. Extra emitters use their own reach, even in mixed bricks.
        float max_level = encoded_lamp_level(lamps.representative);
        vec3 nearest_center = max(abs(brick_offset + 2.0) - 1.5, vec3(0.0));
        if (outside_extra && dot(nearest_center, vec3(1.0)) > max_level) continue;

        float crowding = inversesqrt(float(max(1, source_count)));
        while ((cells.x | cells.y) != 0u) {
            int cell_index = take_first_bit(cells);
            vec3 to_light = brick_offset + vec3(brick_offset_from_bit(cell_index)) + 0.5;
            if (dot(to_light, to_light) >= radius_squared) continue;
            if (outside_extra && dot(abs(to_light), vec3(1.0)) >= max_level) continue;
            RegionalLamp lamp = read_lamp(region_brick, cell_index, lamps.representative);
            add_regional_lamp(lamp, to_light, normal, normal_extent, block_light, crowding, lighting);
        }
    }
}

vec3 lightmap_fill(float level) {
    return vec3(0.42, 0.25, 0.11) * level * level * level;
}

vec3 regional_lighting(vec3 eye_offset, ivec3 owner, vec3 surface_normal, float block_light) {
    vec3 fallback = lightmap_fill(block_light);
    float coverage = regional_coverage(eye_offset);
    if (coverage <= 0.0) return fallback;

    ivec3 regional_owner = owner + cellOrigin() - sectionOrigin() * 16;
    vec3 regional_position = eye_offset + cameraPositionFract + vec3(cameraPositionInt - sectionOrigin() * 16);
    float radius = (block_light > 0.0 ? LAMP_RADIUS : NEAR_LAMP_RADIUS) + 1.0;
    ivec3 first_section = max(ivec3(0), ivec3(floor((regional_position - radius) / 16.0)));
    ivec3 last_section = min(sections - 1, ivec3(floor((regional_position + radius) / 16.0)));
    if (any(greaterThan(first_section, last_section))) return fallback;
    RegionalLighting lighting = RegionalLighting(vec3(0.0), vec3(0.0), 0.0);
    // Walk X, then Z, then Y. Each section already has nested sparse
    // brick and emitter lists, so keep the outer traversal one-dimensional.
    ivec3 section = first_section;
    while (section.y <= last_section.y) {
        vec3 section_offset = vec3(section * 16) - regional_position;
        gather_section_lights(sectionIndex(section), section_offset, regional_owner - section * 16, surface_normal,
                              radius, block_light, lighting);
        if (++section.x > last_section.x) {
            section.x = first_section.x;
            if (++section.z > last_section.z) {
                section.z = first_section.z;
                ++section.y;
            }
        }
    }

    vec3 direct = lighting.extra + lighting.vanilla * smoothstep(0.0, 0.12, block_light);
    // Only unaccounted light drives the fallback. A weak lamp crossing the
    // search boundary cannot switch the entire fallback on or off.
    float residual = max(0.0, block_light - lighting.strongest_level / 15.0);
    return mix(fallback, direct + lightmap_fill(residual), coverage);
}
#endif
