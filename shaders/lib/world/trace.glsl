// Materials captured by the shadow stream. All coordinates refer to the
// current resource pack's atlas, including animated and non-square sprites.
uniform sampler2D blockAtlas, blockNormals, blockSpecular;

uint faceReference(ivec3 cell, vec3 face_normal, bool crossed_plane) {
    uint face_reference = directory[faceSlot(cell, face_normal)];
    if (face_reference == 0u) face_reference = directory[faceSlot(cell, -face_normal)];
    if (face_reference == 0u && crossed_plane) {
        vec3 z_axis = vec3(0.0, 0.0, 1.0);
        face_reference = directory[faceSlot(cell, z_axis)];
        if (face_reference == 0u) face_reference = directory[faceSlot(cell, -z_axis)];
        if (face_reference == 0u) face_reference = directory[faceSlot(cell, vec3(1.0, 0.0, 0.0))];
        if (face_reference == 0u) face_reference = directory[faceSlot(cell, vec3(-1.0, 0.0, 0.0))];
    }
    return face_reference;
}

struct OpticalHit {
    vec3 point;
    vec3 face;
    vec3 base;
    vec2 uv;
    float mip;
    vec3 tangent;
    vec3 bitangent;
    uvec2 cell;
    ivec3 cell_position;
    float maskFill;
};
const int BLOCK_FACE = 0;
const int PARTIAL_FACE = 1;
const int CROSSED_SPRITE = 2;

bool sampleHit(ivec3 cell, uvec2 voxel, vec3 ray_origin, vec3 ray_direction, vec3 face_normal, float hit_distance,
               int face_mapping, out OpticalHit surface_hit) {
    bool crossed_plane = face_mapping == CROSSED_SPRITE;
    vec3 point = ray_origin + ray_direction * hit_distance;
    vec3 local_position = cellSpace(point) - vec3(cell) - 0.5;
    uint face_reference = faceReference(cell, face_normal, crossed_plane);
    if (face_reference == 0u) {
        surface_hit =
            OpticalHit(point, face_normal, cellColor(voxel.x), vec2(0.0), -1.0, vec3(0.0), vec3(0.0), voxel, cell, 0.0);
        return !crossed_plane && !attached_faces(cell_class(voxel.x));
    }
    uvec2 sprite_region = directoryPair(spriteSlot(face_reference & (spriteCount - 1u)));
    vec2 atlas_size = textureSize(blockAtlas, 0);
    vec2 sprite_center = unpackUnorm2x16(sprite_region.x);
    vec2 half_sprite = 0.5 * unpackUnorm2x16(sprite_region.y);
    vec2 sprite_min = round((sprite_center - half_sprite) * atlas_size),
         sprite_max = round((sprite_center + half_sprite) * atlas_size);
    if (any(lessThanEqual(sprite_max, sprite_min))) return false;
    vec3 tint, texture_tangent, texture_bitangent;
    decode_face_attributes(face_reference, face_normal, tint, texture_tangent, texture_bitangent);
    if (crossed_plane) {
        texture_tangent = vec3(face_normal.z, 0.0, -face_normal.x);
        texture_bitangent = vec3(0.0, -1.0, 0.0);
    } else if (face_mapping == PARTIAL_FACE) {
        uvec3 occupied_axes = modelAxes(voxel);
        vec3 bounds_min = vec3(findLSB(occupied_axes)) * 0.125, bounds_max = vec3(findMSB(occupied_axes)) * 0.125;
        local_position = (local_position + 0.5 - bounds_min) / max(bounds_max - bounds_min, vec3(0.125)) - 0.5;
    }
    vec2 sprite_uv = 0.5 + vec2(dot(texture_tangent, local_position), dot(texture_bitangent, local_position));
    if (crossed_plane && any(greaterThan(abs(sprite_uv - 0.5), vec2(0.5)))) return false;
    float span = render_pixel_span(length(ray_origin) + hit_distance)
                 * inversesqrt(max(0.001, abs(dot(ray_direction, face_normal))));
    vec2 footprint = (sprite_max - sprite_min) * span;
    float mip =
        clamp(log2(max(1.0, max(footprint.x, footprint.y))), 0.0, float(textureQueryLevels(blockAtlas) - 1));
    vec2 margin = min(0.5 * (sprite_max - sprite_min), vec2(0.51 * exp2(ceil(mip))));
    vec2 atlas_uv =
        clamp(mix(sprite_min, sprite_max, sprite_uv), sprite_min + margin, sprite_max - margin) / atlas_size;
    vec4 albedo_sample = textureLod(blockAtlas, atlas_uv, mip);
    if (albedo_sample.a < 0.5 && (crossed_plane || attached_faces(cell_class(voxel.x))
                                  || cellId(voxel.x) == MAT_LEAVES || worldEmission(voxel) > 0.0))
        return false;
    vec3 color = mix(cellColor(voxel.x), albedo_sample.rgb * tint, smoothstep(0.08, 0.6, albedo_sample.a));
    surface_hit = OpticalHit(point, face_normal, color, atlas_uv, mip, texture_tangent, texture_bitangent, voxel, cell,
                             worldEmission(voxel) > 0.0 ? spriteMaskFill(sprite_region) : 0.0);
    return true;
}

// A cutout occupies either the two crossing planes through the center or
// the captured boundary faces. Only opaque texels can shorten the ray.
bool cutout_hit(ivec3 cell, uvec2 voxel, vec3 ray_origin, vec3 ray_direction, float entry_distance,
                float exit_distance, out OpticalHit surface_hit) {
    bool found = false;
    bool attached = attached_faces(cell_class(voxel.x));
    vec3 local_origin = cellSpace(ray_origin) - vec3(cell);
    uint planes = attached ? (voxel.y & attachment_mask) : 3u;
    while (planes != 0u) {
        int plane_index = findLSB(planes);
        planes &= planes - 1u;
        vec3 center = vec3(0.5);
        vec3 face_normal = vec3(0.0);
        if (attached) {
            int axis = plane_index >> 1;
            face_normal[axis] = 1.0;
            center[axis] = attachment_plane(plane_index);
        } else {
            face_normal = vec3(0.70710678, 0.0, plane_index == 0 ? 0.70710678 : -0.70710678);
        }
        float cosine = dot(face_normal, ray_direction);
        if (abs(cosine) < 1e-5) continue;
        float hit_distance = dot(center - local_origin, face_normal) / cosine;
        if (hit_distance <= 0.0 || hit_distance < entry_distance || hit_distance >= exit_distance) continue;
        OpticalHit candidate;
        if (sampleHit(cell, voxel, ray_origin, ray_direction, -sign(cosine) * face_normal, hit_distance,
                      attached ? BLOCK_FACE : CROSSED_SPRITE, candidate)) {
            found = true;
            surface_hit = candidate;
            exit_distance = hit_distance;
        }
    }
    return found;
}

// Walk cells in increasing distance along the ray. On an edge or corner,
// advance all tied axes together so zero-width cells cannot block the ray.
bool traceWorld(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit,
                out vec3 transmittance) {
    transmittance = vec3(1.0);
    vec3 grid_origin = cellSpace(ray_origin);
    ivec3 cell = ivec3(floor(grid_origin));
    ivec3 step_direction = ivec3(sign(ray_direction));
    vec3 inverse_direction = grid_inverse(ray_direction);
    vec3 stride = abs(inverse_direction);
    vec3 next_crossing = first_crossing(grid_origin, ray_direction, inverse_direction);
    vec3 face_normal = vec3(0.0);
    float entry_distance = 0.0;
    while (entry_distance < reach && worldContains(cell)) {
        // A surface ray passes through both air and water. Keep every cutout.
        // Advance the same grid walk to its first exit plane in one step.
        uvec2 surfaces = optical_surfaces[brickIndex(cell)];
        if ((surfaces.x | surfaces.y) == 0u) {
            ivec3 offset = cell & 3;
            ivec3 remaining = abs(3 * max(step_direction, ivec3(0)) - offset);
            vec3 boundary = next_crossing + vec3(remaining) * stride;
            entry_distance = min(boundary.x, min(boundary.y, boundary.z));
            bvec3 crossed = lessThanEqual(boundary, vec3(entry_distance));
            // Count intervening cell planes on the other axes. Force the
            // exit axes across the boundary even at grazing incidence.
            vec3 planes = floor((entry_distance - next_crossing) * abs(ray_direction)) + 1.0;
            vec3 crossed_planes = mix(clamp(planes, vec3(0.0), vec3(remaining)), vec3(remaining + 1), crossed);
            ivec3 steps = ivec3(crossed_planes);
            cell += steps * step_direction;
            next_crossing += vec3(steps) * stride;
            face_normal = -vec3(ivec3(crossed) * step_direction);
            continue;
        }
        float exit_distance = min(next_crossing.x, min(next_crossing.y, next_crossing.z));
        int bit_index = brick_bit_index(cell & 3);
        uint occupancy = surfaces[bit_index >> 5];
        bool occupied = (occupancy & (1u << (bit_index & 31))) != 0u;
        uint record = occupied ? directory[cell_geometry_address(cell)] : 0u;
        uint kind = exit_distance > entry_distance ? geometry_kind(record) : KV_AIR;
        if (kind == KV_GLASS && cellId(record) != MAT_ICE) {
            transmittance *= glass_transmission(record & geometry_payload, min(exit_distance, reach) - entry_distance);
        } else if (kind != KV_AIR && kind != KV_UNKNOWN && kind != KV_WATER) {
            uvec2 voxel = worldLoad(cell);
            int material_id = cellId(voxel.x);
            if (attached_faces(cell_class(voxel.x)) || material_id == MAT_FOLIAGE
                || crystal(material_id) || coral(material_id)) {
                if (cutout_hit(cell, voxel, ray_origin, ray_direction, entry_distance, min(exit_distance, reach),
                               surface_hit))
                    return true;
            } else if (entry_distance > 0.0) {
                float hit_distance = entry_distance;
                vec3 face = face_normal;
                bool hit = true;
                if (kind == KV_PARTIAL || kind == KV_THIN) {
                    hit = model_hit(shadow_handle(record), voxel.y, grid_origin - vec3(cell), inverse_direction,
                                    entry_distance, min(exit_distance, reach), face, hit_distance);
                    hit_distance = max(entry_distance, hit_distance);
                }
                if (hit && sampleHit(cell, voxel, ray_origin, ray_direction, safeUnit(face), hit_distance,
                                     kind == KV_PARTIAL ? PARTIAL_FACE : BLOCK_FACE, surface_hit))
                    return true;
            }
        }
        ivec3 crossed_axes = ivec3(lessThanEqual(next_crossing, vec3(exit_distance)));
        face_normal = -vec3(crossed_axes * step_direction);
        cell += crossed_axes * step_direction;
        next_crossing += vec3(crossed_axes) * stride;
        entry_distance = exit_distance;
    }
    return false;
}

bool traceWorld(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit) {
    vec3 transmittance;
    return traceWorld(ray_origin, ray_direction, reach, surface_hit, transmittance);
}
