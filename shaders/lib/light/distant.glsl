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

// The game light level constrains the visibility of each distant source.
// When no source is resident its scalar value carries no colour information.
vec3 regionalLighting(vec3 eye_offset, ivec3 owner, vec3 surface_normal, float blockLight) {
    vec3 fallback = vec3(0.42, 0.25, 0.11) * blockLight * blockLight * blockLight;
    float cover = regionalCoverage(eye_offset);
    if (cover <= 0.0) return fallback;
    vec3 independent = vec3(0.0);
    vec3 regional_position = eye_offset + cameraPositionFract + vec3(cameraPositionInt - sectionOrigin() * 16);
    float radius = (blockLight > 0.0 ? LAMP_RADIUS : NEAR_LAMP_RADIUS) + 1.0;
    ivec3 first_section = max(ivec3(0), ivec3(floor((regional_position - radius) / 16.0)));
    ivec3 last_section = min(sections - 1, ivec3(floor((regional_position + radius) / 16.0)));
    vec3 sum = vec3(0.0);
    float nearest = 1e6, moltenDistance = 1e6;
    for (int section_y = first_section.y; section_y <= last_section.y; section_y++)
        for (int section_z = first_section.z; section_z <= last_section.z; section_z++)
            for (int section_x = first_section.x; section_x <= last_section.x; section_x++) {
                ivec3 section_cell = ivec3(section_x, section_y, section_z);
                int page = sectionIndex(section_cell);
                uvec2 mask = blockLight > 0.0 ? activeBricks[page] : extraBricks[page];
                if ((mask.x | mask.y) == 0u) continue;
                vec3 base = vec3(section_cell * 16) - regional_position;
                while ((mask.x | mask.y) != 0u) {
                    int brick_index = worldTakeBit(mask);
                    vec3 brick = base + vec3(worldOffset4(brick_index) * 4);
                    vec3 edge = max(abs(brick + 2.0) - 2.0, vec3(0.0));
                    if (dot(edge, edge) >= radius * radius) continue;
                    LampBrick lamps = loadLampBrick(page * 64 + brick_index);
                    uvec2 cells = uvec2(lamps.low, lamps.high);
                    // Adjacent lava cells form one radiating medium. Integrate its
                    // nearest visible surface once rather than summing the volume.
                    if (((lamps.representative >> 12u) & 255u) == 15u) {
                        float brick_distance_squared = dot(edge, edge);
                        moltenDistance = min(moltenDistance, brick_distance_squared);
                        continue;
                    }
                    int brickCount = bitCount(cells.x) + bitCount(cells.y);
                    float crowding = inversesqrt(float(max(1, brickCount)));
                    while ((cells.x | cells.y) != 0u) {
                        int index = worldTakeBit(cells);
                        vec3 delta = brick + vec3(worldOffset4(index)) + 0.5;
                        if (ivec3(floor(cellSpace(eye_offset) + delta)) == owner) {
                            nearest = 0.0;
                            continue;
                        }
                        float lamp_distance_squared = dot(delta, delta);
                        if (lamp_distance_squared >= radius * radius) continue;
                        nearest = min(nearest, lamp_distance_squared);
                        uint hash = lampHash(lampTag(page * 64 + brick_index, index));
                        uint entry = directory[tagSlot(hash)];
                        uint code = (entry & 255u) == (hash >> 18u) ? entry >> 8u : lamps.representative;
                        float power = float(code >> 20u);
                        int id = int((code >> 12u) & 255u);
                        vec3 paint = vec3((uvec3(code) >> uvec3(8, 4, 0)) & 15u) / 15.0;
                        vec3 color = useSpriteColour(id) ? spriteTint(paint) : lampFlux(id);
                        if (coral(id) || id == MAT_WARM_LIGHT || id == MAT_SOUL_LIGHT || id == MAT_END_ROD)
                            delta.y += emitterRise(KV_THIN);
                        lamp_distance_squared = dot(delta, delta);
                        float detour = nativeLevel(id, power) - 15.0 * blockLight - dot(abs(delta), vec3(1.0));
                        float vis = 1.0 - smoothstep(1.0, 3.0, detour);
                        float cosine =
                            max(0.0, dot(surface_normal, delta)) * inversesqrt(max(0.0001, lamp_distance_squared));
                        vec3 energy = color
                                      * (cosine * crowding
                                         * lampIntensity(power / 15.0, lamp_distance_squared, panelLight(id)));
                        if (defaultMask(id) > 0.0)
                            independent += energy * vis * nearLampWeight(lamp_distance_squared);
                        else
                            sum += energy * vis;
                    }
                }
            }
    if (moltenDistance < radius * radius) {
        float estimated_distance = max(0.77, 12.075 * (1.0 - blockLight) - 0.205);
        sum += lampFlux(15) * lampIntensity(1.0, estimated_distance * estimated_distance);
    } else if (nearest >= radius * radius)
        return fallback;
    vec3 direct = independent + sum * smoothstep(0.0, 0.12, blockLight);
    return mix(fallback, direct, cover);
}
#endif
