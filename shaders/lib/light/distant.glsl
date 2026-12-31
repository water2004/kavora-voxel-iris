#ifndef KV_DISTANT_LAMPS
#define KV_DISTANT_LAMPS
#include "/lib/light/lamp_geometry.glsl"
#include "/lib/world/regional_lamps.glsl"

float regional_coverage(vec3 eye_offset) {
    return (1.0 - smoothstep(192.0, 224.0, max(abs(eye_offset.x), abs(eye_offset.z))))
           * (1.0 - smoothstep(76.0, 104.0, abs(eye_offset.y)));
}

// The regional directory separates vanilla lamps from extra material glow.
// Only vanilla lamps must be backed by the receiver's block light.
struct RegionalLighting {
    vec3 vanilla;
    vec3 material_glow;
    float strongest_level; // Block light already accounted for, in levels (0..15).
};

const float material_glow_radius_squared = NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS;

// Vanilla block light loses one level per step along a grid axis. Use the
// same Manhattan distance for brick bounds, cell rejection and visibility.
float lightmap_distance(vec3 offset) {
    return dot(abs(offset), vec3(1.0));
}

void add_regional_lamp(RegionalLamp source, vec3 to_cell_center, vec3 normal, float cell_half_extent,
                       float block_light, float crowding, inout RegionalLighting lighting) {
    int material_id = block_material(source.block_class);
    bool material_glow = default_emission_mask(material_id) > 0.0;

    // A light below a floor can explain its lightmap without illuminating
    // the upper face. Record the maximum before rejecting back-facing cells.
    float predicted_level = vanilla_lamp_level(material_id, source.level) - lightmap_distance(to_cell_center);
    if (!material_glow) lighting.strongest_level = max(lighting.strongest_level, predicted_level);

    // An attached sheet can face the receiver even if the cell center does not.
    if (dot(normal, to_cell_center) < -cell_half_extent) return;
    if (material_glow) {
        vec3 gap = max(abs(to_cell_center) - 0.5, vec3(0.0));
        if (dot(gap, gap) >= material_glow_radius_squared) return;
    }

    // A dimmer reading suggests a detour around a blocker. A brighter
    // reading can come from a different lamp, so limit this lamp's share.
    float observed_level = 15.0 * block_light;
    float visibility = 1.0 - smoothstep(1.0, 3.0, predicted_level - observed_level);
    if (!material_glow) {
        float share = saturate(predicted_level / max(observed_level, 1.0));
        visibility *= share * share;
    }
    if (visibility <= 0.0) return;

    // Unmapped emitters carry a captured sprite color. Mapped materials
    // supply their own tint and power, independent of the optical level.
    vec3 source_flux = emitter_tint(material_id, source.tint);
    BlockLamp lamp = block_lamp(source.block_class, source.model, source.level / 15.0, source_flux);
    while (lamp.parts != 0u) {
        LampGeometry shape = take_lamp_part(lamp);
        vec3 to_light = to_cell_center + (shape.center - 0.5);
        float distance_squared = dot(to_light, to_light);
        float facing = dot(normal, to_light);
        if (facing <= 0.0 || (material_glow && distance_squared >= material_glow_radius_squared)) continue;
        float cosine = facing * inversesqrt(max(0.0001, distance_squared));
        float intensity = lamp_intensity(lamp.normalized_level, distance_squared, shape.radius);
        vec3 contribution = lamp.tint * (cosine * crowding * intensity) * visibility;
        if (material_glow)
            lighting.material_glow += contribution * near_lamp_weight(distance_squared);
        else
            lighting.vanilla += contribution;
    }
}

// A 16-block section contains 4 x 4 x 4 bricks. Clip the two light classes
// separately here. The brick walk tests the sphere inside this box.
uvec2 section_support(vec3 to_section_origin, float radius) {
    vec3 receiver_in_section = -to_section_origin;
    const float half_section = 0.5 * float(section_edge);
    const float blocks_to_bricks = 1.0 / float(brick_edge);
    if (any(greaterThanEqual(abs(receiver_in_section - half_section), vec3(half_section + radius)))) return uvec2(0u);
    ivec3 first = max(ivec3(0), ivec3(floor((receiver_in_section - radius) * blocks_to_bricks)));
    ivec3 last = min(ivec3(section_brick_edge - 1), ivec3(floor((receiver_in_section + radius) * blocks_to_bricks)));
    return brick_box(first, last);
}

void gather_section_lights(int page, vec3 to_section_origin, ivec3 owner_in_section, vec3 normal,
                           float search_radius, float block_light, inout RegionalLighting lighting) {
    uvec2 vanilla_mask = block_light > 0.0 ? vanilla_lamp_bricks[page] : uvec2(0);
    uvec2 material_glow_mask = glow_lamp_bricks[page];
    if ((vanilla_mask.x | vanilla_mask.y | material_glow_mask.x | material_glow_mask.y) == 0u) return;
    uvec2 remaining_bricks = (vanilla_mask & section_support(to_section_origin, search_radius))
                           | (material_glow_mask & section_support(to_section_origin, NEAR_LAMP_RADIUS));
    float search_radius_squared = search_radius * search_radius;
    // Half the width of a unit cube projected onto the receiver normal.
    float cell_half_extent = 0.5 * dot(abs(normal), vec3(1.0));
    while ((remaining_bricks.x | remaining_bricks.y) != 0u) {
        int brick_index = take_first_bit(remaining_bricks);
        ivec3 brick_in_section = brick_offset_from_bit(brick_index);
        const float half_brick = 0.5 * float(brick_edge);
        vec3 to_brick_origin = to_section_origin + vec3(brick_in_section * brick_edge);
        vec3 to_brick_center = to_brick_origin + half_brick;
        vec3 gap = max(abs(to_brick_center) - half_brick, vec3(0.0));
        float min_distance_squared = dot(gap, gap);
        if (min_distance_squared >= search_radius_squared) continue;

        bool has_vanilla = (vanilla_mask[brick_index >> 5] & (1u << (brick_index & 31))) != 0u;
        bool beyond_material_glow = min_distance_squared >= material_glow_radius_squared;
        if (!has_vanilla && beyond_material_glow) continue;

        int directory_index = regional_brick_index(page, brick_index);
        LampBrick lamps = read_lamp_brick(directory_index);
        uvec2 cells = lamps.cells;
        // Count the owner for crowding and the lightmap before removing it
        // from the traversal. It must never illuminate its own surface.
        int source_count = bitCount(cells.x) + bitCount(cells.y);
        if ((owner_in_section >> brick_shift) == brick_in_section) {
            int owner_index = brick_bit_index(owner_in_section & (brick_edge - 1));
            uint owner_bit = 1u << (owner_index & 31);
            if ((cells[owner_index >> 5] & owner_bit) != 0u) lighting.strongest_level = 15.0;
            cells[owner_index >> 5] &= ~owner_bit;
        }

        // The brightest entry bounds all vanilla levels. The nearest possible
        // center is half a block inside each face of this four-block brick.
        // Keep mixed bricks until material glow is also out of range.
        float max_level = encoded_lamp_level(lamps.representative);
        vec3 nearest_center_gap = max(abs(to_brick_center) - (half_brick - 0.5), vec3(0.0));
        if (beyond_material_glow && dot(nearest_center_gap, vec3(1.0)) > max_level) continue;

        float crowding = inversesqrt(float(max(1, source_count)));
        while ((cells.x | cells.y) != 0u) {
            int cell_index = take_first_bit(cells);
            vec3 to_cell_center = to_brick_origin + vec3(brick_offset_from_bit(cell_index)) + 0.5;
            if (dot(to_cell_center, to_cell_center) >= search_radius_squared) continue;
            if (beyond_material_glow && lightmap_distance(to_cell_center) >= max_level) continue;
            RegionalLamp source = read_lamp(directory_index, cell_index, lamps.representative);
            add_regional_lamp(source, to_cell_center, normal, cell_half_extent, block_light, crowding, lighting);
        }
    }
}

// Both the fallback and residual lightmap use normalized block light (0..1).
vec3 lightmap_fill(float block_light) {
    return vec3(0.42, 0.25, 0.11) * block_light * block_light * block_light;
}

vec3 regional_lighting(vec3 eye_offset, LampOwner owner, vec3 surface_normal, float block_light) {
    vec3 fallback = lightmap_fill(block_light);
    float coverage = regional_coverage(eye_offset);
    if (coverage <= 0.0) return fallback;

    // The receiver is camera-relative and the owner is a near-grid cell.
    // Subtract the directory origin in integer space to retain sub-block
    // precision even at large world coordinates.
    ivec3 directory_origin = regional_section_origin() * section_edge;
    // Only now is a negative index outside all searchable sections.
    ivec3 regional_owner = owner.present ? owner.cell + voxel_origin() - directory_origin : ivec3(-1);
    vec3 receiver = eye_offset + cameraPositionFract + vec3(cameraPositionInt - directory_origin);

    // The search visits cell centers, but a source can sit near a face.
    // Reserve a block of margin before testing exact emitter positions.
    float search_radius = (block_light > 0.0 ? LAMP_RADIUS : NEAR_LAMP_RADIUS) + 1.0;
    ivec3 first_section = max(ivec3(0), ivec3(floor((receiver - search_radius) / float(section_edge))));
    ivec3 last_section = min(regional_extent - 1, ivec3(floor((receiver + search_radius) / float(section_edge))));
    if (any(greaterThan(first_section, last_section))) return fallback;

    RegionalLighting lighting = RegionalLighting(vec3(0.0), vec3(0.0), 0.0);
    // Walk X, then Z, then Y. Each section already has nested sparse
    // brick and emitter lists, so keep the outer traversal one-dimensional.
    ivec3 section = first_section;
    while (section.y <= last_section.y) {
        ivec3 section_origin = section * section_edge;
        vec3 to_section_origin = vec3(section_origin) - receiver;
        gather_section_lights(regional_section_index(section), to_section_origin, regional_owner - section_origin,
                              surface_normal, search_radius, block_light, lighting);
        if (++section.x > last_section.x) {
            section.x = first_section.x;
            if (++section.z > last_section.z) {
                section.z = first_section.z;
                ++section.y;
            }
        }
    }

    vec3 direct = lighting.material_glow + lighting.vanilla * smoothstep(0.0, 0.12, block_light);
    // Only unaccounted light drives the fallback. A weak lamp crossing the
    // search boundary cannot switch the entire fallback on or off.
    float residual = max(0.0, block_light - lighting.strongest_level / 15.0);
    return mix(fallback, direct + lightmap_fill(residual), coverage);
}
#endif
