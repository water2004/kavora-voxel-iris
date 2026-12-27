#include "/lib/world/scene.glsl"
#include "/lib/world/face_material.glsl"

// The same ray in two coordinate systems. DDA uses the voxel window,
// while shading needs camera-relative positions. Distances are in blocks.
struct OpticalRay {
    vec3 camera_relative_origin;
    vec3 grid_origin;
    vec3 direction;
    vec3 inverse_direction;
};

// A negative mip means only the block color was captured. The shading
// pass reads normal and specular maps only for the accepted atlas texel.
struct OpticalHit {
    vec3 point;           // camera-relative, in blocks
    vec3 face;
    vec3 base;
    vec2 uv;              // normalized atlas coordinates
    float mip;
    vec3 tangent;
    vec3 bitangent;
    uvec2 cell;           // captured material and model words
    ivec3 cell_position;  // integer address in the voxel window
    float mask_coverage;
};

// Materials captured by the shadow stream. All coordinates refer to the
// current resource pack's atlas, including animated and non-square sprites.
uniform sampler2D blockAtlas, blockNormals, blockSpecular;

uint lookup_face_reference(ivec3 cell, vec3 face_normal, bool crossed_plane) {
    uint face_reference = directory[face_address(cell, face_normal)];
    if (face_reference == 0u) face_reference = directory[face_address(cell, -face_normal)];
    // Crossed sprites may have been recorded under either horizontal axis.
    // Keep the captured face first, then its reverse, before trying the others.
    if (face_reference == 0u && crossed_plane) {
        vec3 z_axis = vec3(0.0, 0.0, 1.0);
        face_reference = directory[face_address(cell, z_axis)];
        if (face_reference == 0u) face_reference = directory[face_address(cell, -z_axis)];
        if (face_reference == 0u) face_reference = directory[face_address(cell, vec3(1.0, 0.0, 0.0))];
        if (face_reference == 0u) face_reference = directory[face_address(cell, vec3(-1.0, 0.0, 0.0))];
    }
    return face_reference;
}

const int BLOCK_FACE = 0;
const int PARTIAL_FACE = 1;
const int CROSSED_SPRITE = 2;

// The shape test determines the face. A cutout only becomes a hit if
// its atlas texel covers the ray, including when that ray starts in this cell.
bool sample_optical_face(OpticalRay ray, ivec3 cell, uvec2 voxel, vec3 face_normal, float hit_distance,
                         int face_mapping, out OpticalHit surface_hit) {
    bool crossed_plane = face_mapping == CROSSED_SPRITE;
    vec3 point = ray.camera_relative_origin + ray.direction * hit_distance;
    vec3 local_position = camera_to_grid(point) - vec3(cell) - 0.5;
    uint face_reference = lookup_face_reference(cell, face_normal, crossed_plane);
    // A solid proxy can fall back to its cell color. Without a sprite
    // a crossed or attached sheet would become a solid rectangle.
    if (face_reference == 0u) {
        surface_hit = OpticalHit(point, face_normal, cell_color(voxel.x), vec2(0.0), -1.0,
                                 vec3(0.0), vec3(0.0), voxel, cell, 0.0);
        return !crossed_plane && !attached_faces(cell_class(voxel.x));
    }
    uvec2 sprite_region = directory_pair(sprite_address(face_reference & (sprite_slot_count - 1u)));
    vec2 atlas_size = textureSize(blockAtlas, 0);
    vec2 sprite_min, sprite_max;
    sprite_texel_bounds(sprite_region, atlas_size, sprite_min, sprite_max);
    if (any(lessThanEqual(sprite_max, sprite_min))) return false;

    vec3 tint, texture_tangent, texture_bitangent;
    decode_face_attributes(face_reference, face_normal, tint, texture_tangent, texture_bitangent);
    if (crossed_plane) {
        texture_tangent = vec3(face_normal.z, 0.0, -face_normal.x);
        texture_bitangent = vec3(0.0, -1.0, 0.0);
    } else if (face_mapping == PARTIAL_FACE) {
        uvec3 occupied_axes = unpack_model_axes(voxel.y);
        // Partial faces span the captured bounds, quantized to eighths of
        // a block. Thin faces retain their original block-space UV mapping.
        vec3 bounds_min = vec3(findLSB(occupied_axes)) * 0.125;
        vec3 bounds_max = vec3(findMSB(occupied_axes)) * 0.125;
        local_position = (local_position + 0.5 - bounds_min) / max(bounds_max - bounds_min, vec3(0.125)) - 0.5;
    }
    vec2 sprite_uv = 0.5 + vec2(dot(texture_tangent, local_position), dot(texture_bitangent, local_position));
    if (crossed_plane && any(greaterThan(abs(sprite_uv - 0.5), vec2(0.5)))) return false;

    // Include both legs of the path in the pixel footprint. Clamp to the
    // coarser mip's half texel so filtering cannot reach a neighboring sprite.
    float path_length = length(ray.camera_relative_origin) + hit_distance;
    float incidence_cosine = abs(dot(ray.direction, face_normal));
    float pixel_span = render_pixel_span(path_length) * inversesqrt(max(0.001, incidence_cosine));
    vec2 sprite_size_texels = sprite_max - sprite_min;
    vec2 footprint_texels = sprite_size_texels * pixel_span;
    float footprint_width = max(1.0, max(footprint_texels.x, footprint_texels.y));
    float mip = clamp(log2(footprint_width), 0.0, float(textureQueryLevels(blockAtlas) - 1));
    vec2 margin = min(0.5 * sprite_size_texels, vec2(0.51 * exp2(ceil(mip))));
    vec2 atlas_uv =
        clamp(mix(sprite_min, sprite_max, sprite_uv), sprite_min + margin, sprite_max - margin) / atlas_size;
    vec4 albedo_sample = textureLod(blockAtlas, atlas_uv, mip);
    bool emissive = cell_light_fraction(voxel.x) > 0.0;
    if (albedo_sample.a < 0.5 && (crossed_plane || attached_faces(cell_class(voxel.x))
                                  || cell_material(voxel.x) == MAT_LEAVES || emissive))
        return false;
    vec3 color = mix(cell_color(voxel.x), albedo_sample.rgb * tint, smoothstep(0.08, 0.6, albedo_sample.a));
    float mask_coverage = emissive ? sprite_mask_coverage(sprite_region) : 0.0;
    surface_hit = OpticalHit(point, face_normal, color, atlas_uv, mip, texture_tangent, texture_bitangent,
                             voxel, cell, mask_coverage);
    return true;
}

// Mask order is independent of distance. Keep the closest covered
// plane within [entry_distance, exit_distance), even for multi-face blocks.
bool cutout_hit(OpticalRay ray, ivec3 cell, uvec2 voxel, float entry_distance,
                float exit_distance, out OpticalHit surface_hit) {
    bool found = false;
    bool attached = attached_faces(cell_class(voxel.x));
    vec3 local_origin = ray.grid_origin - vec3(cell);
    // Attachments have one bit per block side. Ordinary cutouts have
    // two diagonal planes through the cell center.
    uint planes = attached ? (voxel.y & attachment_mask) : 3u;
    int face_mapping = attached ? BLOCK_FACE : CROSSED_SPRITE;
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
        float cosine = dot(face_normal, ray.direction);
        if (abs(cosine) < 1e-5) continue;
        float hit_distance = dot(center - local_origin, face_normal) / cosine;
        if (hit_distance <= 0.0 || hit_distance < entry_distance || hit_distance >= exit_distance) continue;
        OpticalHit candidate;
        vec3 facing_normal = -sign(cosine) * face_normal;
        if (sample_optical_face(ray, cell, voxel, facing_normal, hit_distance, face_mapping, candidate)) {
            found = true;
            surface_hit = candidate;
            exit_distance = hit_distance;
        }
    }
    return found;
}

// The starting cell has no entry face. Skip its solid proxy to avoid
// a self-hit, but still test cutout planes ahead of the ray origin.
bool optical_cell_hit(OpticalRay ray, ivec3 cell, uint record, uint kind, vec3 entry_normal,
                      float entry_distance, float exit_distance, out OpticalHit surface_hit) {
    uvec2 voxel = load_voxel(cell);
    int material_id = cell_material(voxel.x);
    if (attached_faces(cell_class(voxel.x)) || material_id == MAT_FOLIAGE
        || crystal(material_id) || coral(material_id))
        return cutout_hit(ray, cell, voxel, entry_distance, exit_distance, surface_hit);

    if (entry_distance <= 0.0) return false;
    float hit_distance = entry_distance;
    vec3 face_normal = entry_normal;
    if (kind == KV_PARTIAL || kind == KV_THIN) {
        vec3 local_origin = ray.grid_origin - vec3(cell);
        if (!model_hit(shadow_handle(record), voxel.y, local_origin, ray.inverse_direction,
                       entry_distance, exit_distance, face_normal, hit_distance)) return false;
        hit_distance = max(entry_distance, hit_distance);
    }
    int face_mapping = kind == KV_PARTIAL ? PARTIAL_FACE : BLOCK_FACE;
    return sample_optical_face(ray, cell, voxel, safeUnit(face_normal), hit_distance, face_mapping, surface_hit);
}
