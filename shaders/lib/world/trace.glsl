// Materials captured by the shadow stream. All coordinates refer to the
// current resource pack's atlas, including animated and non-square sprites.
uniform sampler2D blockAtlas, blockNormals, blockSpecular;
float pixelSpan(float distanceToEye) {
    return 2.0 * length(gbufferProjectionInverse[1].xyz) * distanceToEye / renderSize().y;
}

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
    float maskFill;
};
bool sampleHit(ivec3 cell, uvec2 voxel, vec3 ray_origin, vec3 ray_direction, vec3 face_normal, float hit_distance,
               bool crossed_plane, out OpticalHit surface_hit) {
    vec3 point = ray_origin + ray_direction * hit_distance;
    vec3 local_position = cellSpace(point) - vec3(cell) - 0.5;
    uint face_reference = faceReference(cell, face_normal, crossed_plane);
    if (face_reference == 0u) {
        surface_hit =
            OpticalHit(point, face_normal, cellColor(voxel.x), vec2(0.0), -1.0, vec3(0.0), vec3(0.0), voxel, 0.0);
        return !crossed_plane;
    }
    uvec2 sprite_region = directoryPair(spriteSlot(face_reference & (spriteCount - 1u)));
    vec2 atlas_size = textureSize(blockAtlas, 0);
    vec2 sprite_center = unpackUnorm2x16(sprite_region.x);
    vec2 half_sprite = 0.5 * unpackUnorm2x16(sprite_region.y);
    vec2 sprite_min = round((sprite_center - half_sprite) * atlas_size),
         sprite_max = round((sprite_center + half_sprite) * atlas_size);
    if (any(lessThanEqual(sprite_max, sprite_min))) return false;
    vec3 tint = vec3((uvec3(face_reference) >> uvec3(28, 24, 20)) & 15u) / 15.0;
    uint orientation_bits = (face_reference >> 16u) & 15u;
    vec3 texture_tangent = vec3(0.0);
    texture_tangent[(orientation_bits >> 1u) & 3u] = (orientation_bits & 1u) != 0u ? 1.0 : -1.0;
    vec3 texture_bitangent = cross(texture_tangent, face_normal) * ((orientation_bits & 8u) != 0u ? 1.0 : -1.0);
    if (crossed_plane) {
        texture_tangent = vec3(face_normal.z, 0.0, -face_normal.x);
        texture_bitangent = vec3(0.0, -1.0, 0.0);
    } else if (worldKind(voxel) == KV_PARTIAL) {
        uvec3 occupied_axes = modelAxes(voxel);
        vec3 bounds_min = vec3(findLSB(occupied_axes)) * 0.125, bounds_max = vec3(findMSB(occupied_axes)) * 0.125;
        local_position = (local_position + 0.5 - bounds_min) / max(bounds_max - bounds_min, vec3(0.125)) - 0.5;
    }
    vec2 sprite_uv = 0.5 + vec2(dot(texture_tangent, local_position), dot(texture_bitangent, local_position));
    if (crossed_plane && any(greaterThan(abs(sprite_uv - 0.5), vec2(0.5)))) return false;
    float span = pixelSpan(length(ray_origin) + hit_distance)
                 * inversesqrt(max(0.001, abs(dot(ray_direction, face_normal))));
    vec2 footprint = (sprite_max - sprite_min) * span;
    float mip =
        clamp(log2(max(1.0, max(footprint.x, footprint.y))), 0.0, float(textureQueryLevels(blockAtlas) - 1));
    vec2 margin = min(0.5 * (sprite_max - sprite_min), vec2(0.51 * exp2(ceil(mip))));
    vec2 atlas_uv =
        clamp(mix(sprite_min, sprite_max, sprite_uv), sprite_min + margin, sprite_max - margin) / atlas_size;
    vec4 albedo_sample = textureLod(blockAtlas, atlas_uv, mip);
    if (albedo_sample.a < 0.5 && (crossed_plane || cellId(voxel.x) == MAT_LEAVES || worldEmission(voxel) > 0.0))
        return false;
    vec3 color = mix(cellColor(voxel.x), albedo_sample.rgb * tint, smoothstep(0.08, 0.6, albedo_sample.a));
    surface_hit = OpticalHit(point, face_normal, color, atlas_uv, mip, texture_tangent, texture_bitangent, voxel,
                             worldEmission(voxel) > 0.0 ? spriteMaskFill(sprite_region) : 0.0);
    return true;
}

// Test both cutout sheets, retaining the closest opaque texel. Entering
// a cell does not imply hitting a leaf or a blade of grass.
bool crossHit(ivec3 cell, uvec2 voxel, vec3 ray_origin, vec3 ray_direction, float entry_distance,
              float exit_distance, out OpticalHit surface_hit) {
    bool found = false;
    vec3 center_offset = vec3(cell) + 0.5 - cellSpace(ray_origin);
    for (int plane_index = 0; plane_index < 2; plane_index++) {
        vec3 face_normal = vec3(0.70710678, 0.0, plane_index == 0 ? 0.70710678 : -0.70710678);
        float cosine = dot(face_normal, ray_direction);
        if (abs(cosine) < 1e-5) continue;
        float hit_distance = dot(center_offset, face_normal) / cosine;
        if (hit_distance < entry_distance || hit_distance >= exit_distance) continue;
        OpticalHit candidate;
        if (sampleHit(cell, voxel, ray_origin, ray_direction, -sign(cosine) * face_normal, hit_distance, true,
                      candidate)) {
            found = true;
            surface_hit = candidate;
            exit_distance = hit_distance;
        }
    }
    return found;
}

// Walk cells in increasing distance along the ray. On an edge or corner,
// advance all tied axes together so zero-width cells cannot block the ray.
bool traceWorld(vec3 ray_origin, vec3 ray_direction, float reach, out OpticalHit surface_hit) {
    vec3 grid_origin = cellSpace(ray_origin);
    ivec3 cell = ivec3(floor(grid_origin));
    ivec3 step_direction = ivec3(sign(ray_direction));
    vec3 stride = 1.0 / max(abs(ray_direction), vec3(1e-6));
    vec3 inverse_direction = mix(-stride, stride, greaterThanEqual(ray_direction, vec3(0.0)));
    vec3 next_crossing =
        mix(fract(grid_origin), 1.0 - fract(grid_origin), greaterThanEqual(ray_direction, vec3(0.0))) * stride;
    vec3 face_normal = vec3(0.0);
    float entry_distance = 0.0;
    while (entry_distance < reach && worldContains(cell)) {
        float exit_distance = min(next_crossing.x, min(next_crossing.y, next_crossing.z));
        uvec2 voxel = worldLoad(cell);
        uint kind = worldKind(voxel);
        int material_id = cellId(voxel.x);
        if (material_id == MAT_FOLIAGE || crystal(material_id) || coral(material_id)) {
            if (crossHit(cell, voxel, ray_origin, ray_direction, entry_distance, min(exit_distance, reach),
                         surface_hit))
                return true;
        } else if (entry_distance > 0.0 && voxel.x != 0u && kind != KV_WATER && material_id != MAT_TINTED_GLASS
                   && material_id != MAT_CLEAR_GLASS) {
            float hit_distance = entry_distance;
            vec3 face = face_normal;
            bool hit = true;
            if (kind == KV_PARTIAL || kind == KV_THIN) {
                hit = shapeHit(voxel, grid_origin - vec3(cell), inverse_direction, entry_distance,
                               min(exit_distance, reach), face, hit_distance);
                hit_distance = max(entry_distance, hit_distance);
            }
            if (hit
                && sampleHit(cell, voxel, ray_origin, ray_direction, safeUnit(face), hit_distance, false,
                             surface_hit))
                return true;
        }
        ivec3 crossed_axes = ivec3(lessThanEqual(next_crossing, vec3(exit_distance)));
        face_normal = -vec3(crossed_axes * step_direction);
        cell += crossed_axes * step_direction;
        next_crossing += vec3(crossed_axes) * stride;
        entry_distance = exit_distance;
    }
    return false;
}
