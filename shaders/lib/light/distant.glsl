#ifndef KV_DISTANT_LAMPS
#define KV_DISTANT_LAMPS
#include "/lib/light/field.glsl"
// Keep all lamp stencils inside the fine window. The transition depends on
// the eye, not on the 8 m recentering of the voxel storage.
float lampCoverage(vec3 eye_offset) {
    return (1.0 - smoothstep(37.0, 46.0, length(eye_offset.xz)))
           * (1.0 - smoothstep(10.0, 15.0, abs(eye_offset.y)));
}

float regionalCoverage(vec3 eye_offset) {
    return (1.0 - smoothstep(192.0, 224.0, max(abs(eye_offset.x), abs(eye_offset.z))))
           * (1.0 - smoothstep(76.0, 104.0, abs(eye_offset.y)));
}

// Extra emissive materials have no vanilla lightmap signal. Only the
// vanilla sources fade with block light. Lava contributes once per receiver.
struct RegionalLighting {
    vec3 vanilla;
    vec3 extra;
    bool has_source;
    bool has_lava;
};

void add_regional_lamp(RegionalLamp lamp, vec3 to_light, vec3 normal, float block_light, float crowding,
                       inout RegionalLighting lighting) {
    int material_id = lamp.material;
    if (coral(material_id) || material_id == MAT_WARM_LIGHT || material_id == MAT_SOUL_LIGHT
        || material_id == MAT_END_ROD)
        to_light.y += emitterRise(KV_THIN);

    bool extra = defaultMask(material_id) > 0.0;
    float distance_squared = dot(to_light, to_light);
    float facing = dot(normal, to_light);
    if (facing <= 0.0 || (extra && distance_squared >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS)) return;

    // Vanilla loses one level per block. Excess attenuation beyond the
    // shortest grid path suggests an occluder between receiver and source.
    float path_length = dot(abs(to_light), vec3(1.0));
    float detour = nativeLevel(material_id, lamp.level) - 15.0 * block_light - path_length;
    float visibility = 1.0 - smoothstep(1.0, 3.0, detour);
    float cosine = facing * inversesqrt(max(0.0001, distance_squared));
    vec3 color = useSpriteColour(material_id) ? spriteTint(lamp.tint) : lampFlux(material_id);
    float intensity = lampIntensity(lamp.level / 15.0, distance_squared, panelLight(material_id));
    vec3 contribution = color * (cosine * crowding * intensity) * visibility;
    if (extra)
        lighting.extra += contribution * nearLampWeight(distance_squared);
    else
        lighting.vanilla += contribution;
}

void gather_section_lights(int page, vec3 section_offset, vec3 receiver, ivec3 owner, vec3 normal,
                           float radius_squared, float block_light, inout RegionalLighting lighting) {
    uvec2 vanilla = block_light > 0.0 ? vanillaBricks[page] : uvec2(0);
    uvec2 bricks = vanilla | extraBricks[page];
    while ((bricks.x | bricks.y) != 0u) {
        int brick_index = worldTakeBit(bricks);
        vec3 brick_offset = section_offset + vec3(worldOffset4(brick_index) * 4);
        vec3 to_bounds = max(abs(brick_offset + 2.0) - 2.0, vec3(0.0));
        float min_distance_squared = dot(to_bounds, to_bounds);
        if (min_distance_squared >= radius_squared) continue;

        // Short-range lamps stop contributing before they stop suppressing
        // the lightmap fallback. Preserve the latter test at its original radius.
        bool has_vanilla = (vanilla[brick_index >> 5] & (1u << (brick_index & 31))) != 0u;
        bool outside_reach = !has_vanilla && min_distance_squared >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;
        if (outside_reach && (lighting.has_source || block_light <= 0.0)) continue;

        int region_brick = page * 64 + brick_index;
        LampBrick lamps = loadLampBrick(region_brick);
        if (lamp_material(lamps.representative) == MAT_LAVA) {
            lighting.has_lava = true;
            continue;
        }
        uvec2 cells = uvec2(lamps.low, lamps.high);
        int source_count = bitCount(cells.x) + bitCount(cells.y);
        float crowding = inversesqrt(float(max(1, source_count)));
        while ((cells.x | cells.y) != 0u) {
            int cell_index = worldTakeBit(cells);
            vec3 to_light = brick_offset + vec3(worldOffset4(cell_index)) + 0.5;
            // Self emission is shaded separately. A known owner must still
            // suppress the warm fallback, even if no other source is visible.
            if (ivec3(floor(receiver + to_light)) == owner) {
                lighting.has_source = true;
                continue;
            }
            if (dot(to_light, to_light) >= radius_squared) continue;
            lighting.has_source = true;
            if (outside_reach) break;
            RegionalLamp lamp = read_lamp(region_brick, cell_index, lamps.representative);
            add_regional_lamp(lamp, to_light, normal, block_light, crowding, lighting);
        }
    }
}

vec3 regionalLighting(vec3 eye_offset, ivec3 owner, vec3 surface_normal, float block_light) {
    vec3 fallback = vec3(0.42, 0.25, 0.11) * block_light * block_light * block_light;
    float coverage = regionalCoverage(eye_offset);
    if (coverage <= 0.0) return fallback;

    vec3 receiver = cellSpace(eye_offset);
    vec3 regional_position = eye_offset + cameraPositionFract + vec3(cameraPositionInt - sectionOrigin() * 16);
    float radius = (block_light > 0.0 ? LAMP_RADIUS : NEAR_LAMP_RADIUS) + 1.0;
    ivec3 first_section = max(ivec3(0), ivec3(floor((regional_position - radius) / 16.0)));
    ivec3 last_section = min(sections - 1, ivec3(floor((regional_position + radius) / 16.0)));
    RegionalLighting lighting = RegionalLighting(vec3(0.0), vec3(0.0), false, false);
    for (int section_y = first_section.y; section_y <= last_section.y; section_y++)
        for (int section_z = first_section.z; section_z <= last_section.z; section_z++)
            for (int section_x = first_section.x; section_x <= last_section.x; section_x++) {
                ivec3 section = ivec3(section_x, section_y, section_z);
                vec3 section_offset = vec3(section * 16) - regional_position;
                gather_section_lights(sectionIndex(section), section_offset, receiver, owner, surface_normal,
                                      radius * radius, block_light, lighting);
            }

    if (lighting.has_lava) {
        float estimated_distance = max(0.77, 12.075 * (1.0 - block_light) - 0.205);
        lighting.vanilla += lampFlux(MAT_LAVA) * lampIntensity(1.0, estimated_distance * estimated_distance);
    } else if (!lighting.has_source)
        return fallback;

    vec3 direct = lighting.extra + lighting.vanilla * smoothstep(0.0, 0.12, block_light);
    return mix(fallback, direct, coverage);
}
#endif
