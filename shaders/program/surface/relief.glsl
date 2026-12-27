// Trace the columns of the selected height mip. XY is measured in cells,
// Z in depths below the nominal face. Keep the ray continuous at a seam,
// wrapping only the lookup into the same sprite, never the adjacent atlas.
ivec2 reliefCell(ivec2 cell, ivec2 sprite_size) {
    return cell - ivec2(floor(vec2(cell) / vec2(sprite_size))) * sprite_size;
}

struct ReliefHit {
    vec3 position;
    vec2 wall_normal;
    ivec2 cell;
    float height_above_ray;
};

// Both the eye and light rays walk the same sprite columns. A shadow
// query measures the height above the ray, not the visible surface depth.
bool traceRelief(ivec4 tile, int mip, vec3 start, vec2 delta, float limit, bool shadow, out ReliefHit hit) {
    hit = ReliefHit(start, vec2(0.0), ivec2(floor(start.xy)), 0.0);
    ivec2 step_direction = ivec2(sign(delta));
    vec2 stride = 1.0 / max(abs(delta), vec2(1e-20));
    vec2 edge = mix(fract(start.xy), 1.0 - fract(start.xy), greaterThanEqual(delta, vec2(0.0))) * stride;
    float enter = 0.0;
    while (enter < limit) {
        ivec2 pixel = tile.xy + reliefCell(hit.cell, tile.zw);
        float depth = 1.0 - texelFetch(normals, pixel, mip).a;
        float leave = min(edge.x, edge.y);
        if (shadow) {
            float occluder_height = start.z - enter - depth;
            if (occluder_height > 1e-6) {
                hit.height_above_ray = occluder_height;
                return true;
            }
        } else if (depth <= leave) {
            if (depth >= enter) hit.wall_normal = vec2(0.0);
            float hit_depth = max(enter, depth);
            hit.position = vec3(start.xy + delta * hit_depth, hit_depth);
            return true;
        }
        bvec2 axes = lessThanEqual(edge, vec2(leave));
        ivec2 cell_step = ivec2(axes) * step_direction;
        hit.cell += cell_step;
        hit.wall_normal = -vec2(cell_step);
        edge += mix(vec2(0.0), stride, axes);
        enter = leave;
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
    if (!traceRelief(tile, mip, start, light_slope * vec2(tile.zw), reach, true, blocker)) return 1.0;
    return mix(minimum_visibility, 1.0, exp(-blocker.height_above_ray * 6.0));
}

struct ReliefSurface {
    vec2 uv;
    vec3 wall_normal;
    float sun_visibility;
    float displacement;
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
    ivec4 tile = sprite >> mip;
    vec2 start = position * vec2(tile.zw);
    ReliefHit hit;
    if (!traceRelief(tile, mip, vec3(start, 0.0), slope * vec2(tile.zw), 1.000001, false, hit))
        return ReliefSample(vec2(0.0), vec2(0.0), 1.0, 0.0);

    // On a wall use the occupied column. On top, leave the UV continuous
    // so the material sampler can integrate its own footprint.
    vec2 texel = mix(hit.position.xy, vec2(hit.cell) + 0.5, notEqual(hit.wall_normal, vec2(0.0)));
    vec2 wall = hit.wall_normal * inversesqrt(max(1.0, dot(hit.wall_normal, hit.wall_normal)));
    return ReliefSample((texel - start) / vec2(tile.zw), wall,
                        relief_visibility(tile, mip, hit, tangent_light), hit.position.z);
}

ReliefSurface relief_surface(vec2 surface_uv, mat3 texture_to_world, vec2 uv_step_x, vec2 uv_step_y, bool enabled) {
    ReliefSurface surface = ReliefSurface(surface_uv, vec3(0.0), 1.0, 0.0);
    if (!enabled || is_foliage(block_material(surface_class)) || dot(texture_to_world[0], texture_to_world[0]) < 0.5)
        return surface;
    vec3 tangent_view = (pos_relative_to_camera - gbufferModelViewInverse[3].xyz) * texture_to_world;
    if (tangent_view.z >= 0.0) return surface;
    vec2 atlas_size = vec2(textureSize(normals, 0));
    ivec2 first_texel =
        max(ivec2(0), ivec2(round((block_texture_center_uv - block_texture_half_size_uv) * atlas_size)));
    ivec2 texel_limit =
        min(ivec2(atlas_size), ivec2(round((block_texture_center_uv + block_texture_half_size_uv) * atlas_size)));
    ivec2 sprite_size = texel_limit - first_texel;
    if (any(lessThanEqual(sprite_size, ivec2(0)))) return surface;

    // Bound the long axis at grazing angles. Area alone can leave a
    // whole row of unresolved columns represented by a single point.
    vec2 texel_dx = uv_step_x * atlas_size, texel_dy = uv_step_y * atlas_size;
    float area = abs(texel_dx.x * texel_dy.y - texel_dx.y * texel_dy.x);
    float major_squared = max(dot(texel_dx, texel_dx), dot(texel_dy, texel_dy));
    float lod = 0.5 * log2(max(1.0, max(area, 0.25 * major_squared)));
    int aligned_mip = findLSB(first_texel.x | first_texel.y | sprite_size.x | sprite_size.y);
    int last_mip = min(aligned_mip, textureQueryLevels(normals) - 1);
    int mip = int(lod);
    if (mip > last_mip) return surface;

    vec2 slope = KV_HEIGHT * tangent_view.xy;
    float projected_depth = max(-tangent_view.z, max(abs(slope.x), abs(slope.y)));
    slope /= projected_depth;
    vec3 tangent_light = keyDir() * texture_to_world;
    ivec4 sprite = ivec4(first_texel, sprite_size);
    vec2 position = (surface_uv * atlas_size - vec2(first_texel)) / vec2(sprite_size);
    ReliefSample fine = relief_level(sprite, mip, position, slope, tangent_light);
    // A level that straddles sprite boundaries cannot describe a column.
    // Integrate the last resolvable sample into the flat filtered surface.
    float blend = smoothstep(0.0, 1.0, fract(lod));
    ReliefSample coarse = ReliefSample(vec2(0.0), vec2(0.0), 1.0, 0.0);
    if (mip < last_mip && blend > 0.0)
        coarse = relief_level(sprite, mip + 1, position, slope, tangent_light);
    vec2 offset = mix(fine.offset, coarse.offset, blend);
    vec2 hit_uv = fract(position + offset) * vec2(sprite_size);
    surface.uv = (vec2(first_texel) + clamp(hit_uv, vec2(0.5), vec2(sprite_size) - 0.5)) / atlas_size;
    surface.wall_normal = texture_to_world * vec3(mix(fine.wall, coarse.wall, blend), 0.0);
    surface.displacement = mix(fine.depth, coarse.depth, blend) * KV_HEIGHT * length(tangent_view) / projected_depth;
    surface.sun_visibility = mix(fine.visibility, coarse.visibility, blend);
    return surface;
}
