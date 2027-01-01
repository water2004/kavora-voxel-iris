#include "/lib/surface/wetness.glsl"

// Keep the ray continuous across sprite boundaries. Only the atlas
// lookup wraps, including when the ray crosses a negative texel index.
ivec2 relief_cell(ivec2 cell, ivec2 sprite_size) {
    return cell - ivec2(floor(vec2(cell) / vec2(sprite_size))) * sprite_size;
}

struct ReliefHit {
    vec3 position;          // XY in local mip texels, Z in normalized depth below the face
    vec2 wall_normal;       // steps against the ray, zero for the top of a column
    ivec2 cell;             // unwrapped texel occupied by the column
    float height_above_ray; // shadow query only, in the same normalized depth units
};

// The eye ray starts at the face and descends. The shadow ray starts
// at that hit and ascends. Both advance in positive depth increments,
// with XY measured in mip texels per unit depth.
bool trace_relief(ivec4 tile, int mip, vec3 start, vec2 texels_per_depth, float depth_limit,
                 bool shadow_query, out ReliefHit hit) {
    hit = ReliefHit(start, vec2(0.0), ivec2(floor(start.xy)), 0.0);
    ivec2 step_direction = ivec2(sign(texels_per_depth));
    vec2 depth_per_texel = 1.0 / max(abs(texels_per_depth), vec2(1e-20));
    vec2 first_gap = mix(fract(start.xy), 1.0 - fract(start.xy), greaterThanEqual(texels_per_depth, vec2(0.0)));
    vec2 next_crossing = first_gap * depth_per_texel;
    float entry_depth = 0.0;
    while (entry_depth < depth_limit) {
        ivec2 atlas_texel = tile.xy + relief_cell(hit.cell, tile.zw);
        float column_depth = 1.0 - texelFetch(normals, atlas_texel, mip).a;
        float exit_depth = min(next_crossing.x, next_crossing.y);
        if (shadow_query) {
            float occluder_height = start.z - entry_depth - column_depth;
            if (occluder_height > 1e-6) {
                hit.height_above_ray = occluder_height;
                return true;
            }
        } else if (column_depth <= exit_depth) {
            if (column_depth >= entry_depth) hit.wall_normal = vec2(0.0);
            float hit_depth = max(entry_depth, column_depth);
            hit.position = vec3(start.xy + texels_per_depth * hit_depth, hit_depth);
            return true;
        }
        bvec2 axes = lessThanEqual(next_crossing, vec2(exit_depth));
        ivec2 cell_step = ivec2(axes) * step_direction;
        hit.cell += cell_step;
        hit.wall_normal = -vec2(cell_step);
        next_crossing += mix(vec2(0.0), depth_per_texel, axes);
        entry_depth = exit_depth;
    }
    return false;
}

float relief_visibility(ivec4 tile, int mip, ReliefHit surface, vec3 tangent_light) {
    if (KV_PARALLAX_SHADOW <= 0.0 || tangent_light.z <= 0.0 || surface.position.z <= 0.0) return 1.0;
    vec2 light_slope = KV_HEIGHT * tangent_light.xy / tangent_light.z;
    float minimum_visibility = clamp(1.0 - 0.68 * KV_PARALLAX_SHADOW, 0.0, 1.0);
    if (dot(surface.wall_normal, light_slope) < 0.0) return minimum_visibility;

    vec3 start = surface.position;
    start.xy += surface.wall_normal * 1e-4;
    float reach = min(start.z, 1.0 / max(1e-7, max(abs(light_slope.x), abs(light_slope.y))));
    ReliefHit blocker;
    if (!trace_relief(tile, mip, start, light_slope * vec2(tile.zw), reach, true, blocker)) return 1.0;
    return mix(minimum_visibility, 1.0, exp(-blocker.height_above_ray * 6.0));
}

struct ReliefSurface {
    vec2 uv;
    vec3 wall_normal;
    float sun_visibility;
    float displacement;
    float depression; // metres below the surrounding relief, negative on raised areas
};

// Keep offsets in the continuous sprite domain. Two mip levels may hit
// opposite sides of the wrap even when their intersections nearly agree.
struct ReliefSample {
    vec2 offset;
    vec2 wall;
    float visibility;
    float depth;
};

ReliefSample relief_level(ivec4 sprite, int mip, vec2 position, vec2 slope, vec3 tangent_light) {
    // Both rays use this mip's exact sprite rectangle, XY origin and ZW
    // extent in texels. The alignment check below makes the shift lossless.
    ivec4 tile = sprite >> mip;
    vec2 start = position * vec2(tile.zw);
    // A wet surface still has a height map with parallax disabled. Read
    // the column under the original UV without launching either ray.
    if (!enable_parallax) {
        ivec2 texel = tile.xy + relief_cell(ivec2(floor(start)), tile.zw);
        float depth = 1.0 - texelFetch(normals, texel, mip).a;
        return ReliefSample(vec2(0.0), vec2(0.0), 1.0, depth);
    }
    ReliefHit hit;
    if (!trace_relief(tile, mip, vec3(start, 0.0), slope * vec2(tile.zw), 1.000001, false, hit))
        return ReliefSample(vec2(0.0), vec2(0.0), 1.0, 0.0);

    // On a wall use the occupied column. On top, leave the UV continuous
    // so the material sampler can integrate its own footprint.
    vec2 texel = mix(hit.position.xy, vec2(hit.cell) + 0.5, notEqual(hit.wall_normal, vec2(0.0)));
    vec2 wall = hit.wall_normal * inversesqrt(max(1.0, dot(hit.wall_normal, hit.wall_normal)));
    return ReliefSample((texel - start) / vec2(tile.zw), wall,
                        relief_visibility(tile, mip, hit, tangent_light), hit.position.z);
}

// Average the surrounding height at the scale of a puddle. The block
// atlas can use nearest filtering. Interpolate explicitly inside the
// aligned sprite so a mip texel edge never becomes a step in water level.
float relief_depression(ivec4 sprite, int last_mip, vec2 position, float lod, float depth) {
    int basin_mip = min(last_mip, max(0, findMSB(min(sprite.z, sprite.w)) - 2));
    float resolved = smoothstep(0.0, 1.0, float(basin_mip + 1) - lod);
    if (resolved == 0.0) return 0.0;

    ivec4 tile = sprite >> basin_mip;
    vec2 sample_texel = fract(position) * vec2(tile.zw) - 0.5;
    ivec2 lower = ivec2(floor(sample_texel));
    ivec2 upper = tile.xy + min(lower + 1, tile.zw - 1);
    lower = tile.xy + max(lower, ivec2(0));
    vec2 blend = fract(sample_texel);
    float row0 = mix(texelFetch(normals, lower, basin_mip).a,
                     texelFetch(normals, ivec2(upper.x, lower.y), basin_mip).a, blend.x);
    float row1 = mix(texelFetch(normals, ivec2(lower.x, upper.y), basin_mip).a,
                     texelFetch(normals, upper, basin_mip).a, blend.x);
    float mean_depth = 1.0 - mix(row0, row1, blend.y);
    return (depth - mean_depth) * KV_HEIGHT * resolved;
}

ReliefSurface relief_surface(vec2 surface_uv, mat3 texture_to_world, vec2 uv_step_x, vec2 uv_step_y,
                             AtlasSprite atlas_sprite, bool has_sprite) {
    ReliefSurface surface = ReliefSurface(surface_uv, vec3(0.0), 1.0, 0.0, 0.0);
    int material = block_material(surface_class);
    if (!has_sprite || is_foliage(material) || dot(texture_to_world[0], texture_to_world[0]) < 0.5) return surface;
    float face_up = texture_to_world[2].y;
    bool wet_top = can_pool(material, face_up, potential_film(block_and_sky_light.y, face_up));
    if (!enable_parallax && !wet_top) return surface;
    vec3 tangent_view = (pos_relative_to_camera - gbufferModelViewInverse[3].xyz) * texture_to_world;
    if (tangent_view.z >= 0.0) return surface;
    vec2 atlas_size = vec2(textureSize(normals, 0));
    // Iris binds a single texel when the pack has no normal atlas.
    // A sprite straddling its center can round to a valid 1x1 rectangle,
    // pinning every albedo lookup to (0.5, 0.5) on the block atlas.
    if (atlas_size == vec2(1.0)) return surface;

    vec2 lower_edge, upper_edge;
    sprite_texel_bounds(atlas_sprite, atlas_size, lower_edge, upper_edge);
    ivec2 first_texel = max(ivec2(0), ivec2(lower_edge));
    ivec2 texel_limit = min(ivec2(atlas_size), ivec2(upper_edge));
    ivec2 sprite_size = texel_limit - first_texel;
    if (any(lessThanEqual(sprite_size, ivec2(0)))) return surface;

    // Bound the long axis at grazing angles. Area alone can leave a
    // whole row of unresolved columns represented by a single point.
    vec2 texel_dx = uv_step_x * atlas_size, texel_dy = uv_step_y * atlas_size;
    float area = abs(texel_dx.x * texel_dy.y - texel_dx.y * texel_dy.x);
    float major_squared = max(dot(texel_dx, texel_dx), dot(texel_dy, texel_dy));
    float lod = 0.5 * log2(max(1.0, max(area, 0.25 * major_squared)));
    // The shared trailing zeros count how many times the origin and
    // extent can be halved before a mip texel straddles a sprite edge.
    int aligned_mip = findLSB(first_texel.x | first_texel.y | sprite_size.x | sprite_size.y);
    int last_mip = min(aligned_mip, textureQueryLevels(normals) - 1);
    int mip = int(lod);
    if (mip > last_mip) return surface;

    vec2 slope = KV_HEIGHT * tangent_view.xy;
    float projected_depth = max(-tangent_view.z, max(abs(slope.x), abs(slope.y)));
    slope /= projected_depth;
    vec3 tangent_light = key_light_direction() * texture_to_world;
    ivec4 sprite = ivec4(first_texel, sprite_size);
    vec2 position = (surface_uv * atlas_size - vec2(first_texel)) / vec2(sprite_size);
    ReliefSample fine = relief_level(sprite, mip, position, slope, tangent_light);
    // A level that straddles sprite boundaries cannot describe a column.
    // Integrate the last resolvable sample into the flat filtered surface.
    float blend = smoothstep(0.0, 1.0, fract(lod));
    ReliefSample coarse = ReliefSample(vec2(0.0), vec2(0.0), 1.0, 0.0);
    if (mip < last_mip && blend > 0.0)
        coarse = relief_level(sprite, mip + 1, position, slope, tangent_light);
    // A flat texel in a partially mapped pack must preserve the mesh UV,
    // including sub-texel edges on cropped or rotated faces.
    float depth = mix(fine.depth, coarse.depth, blend);
    vec2 offset = mix(fine.offset, coarse.offset, blend);
    if (wet_top) {
        // At the last mip the parallax offset fades to zero. Compare heights
        // before that fade so a level surface stays level as it recedes.
        float sampled_depth = mip == last_mip ? fine.depth : depth;
        surface.depression = relief_depression(sprite, last_mip, position + offset, lod, sampled_depth);
    }
    if (!enable_parallax || depth == 0.0) return surface;
    vec2 hit_texel = fract(position + offset) * vec2(sprite_size);
    surface.uv = (vec2(first_texel) + clamp(hit_texel, vec2(0.5), vec2(sprite_size) - 0.5)) / atlas_size;
    surface.wall_normal = texture_to_world * vec3(mix(fine.wall, coarse.wall, blend), 0.0);
    surface.displacement = depth * KV_HEIGHT * length(tangent_view) / projected_depth;
    surface.sun_visibility = mix(fine.visibility, coarse.visibility, blend);
    return surface;
}
