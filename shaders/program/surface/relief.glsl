// Trace the columns of the selected height mip. XY is measured in cells,
// Z in depths below the nominal face. Keep the ray continuous at a seam,
// wrapping only the lookup into the same sprite, never the adjacent atlas.
ivec2 reliefCell(ivec2 cell, ivec2 size) {
    return cell - ivec2(floor(vec2(cell) / vec2(size))) * size;
}

bool traceRelief(ivec4 tile, int mip, vec3 start, vec2 delta, float limit, bool shadow, out vec3 hit, out vec2 wall,
                 out ivec2 cell) {
    ivec2 stepDir = ivec2(sign(delta));
    vec2 stride = 1.0 / max(abs(delta), vec2(1e-20));
    vec2 edge = mix(fract(start.xy), 1.0 - fract(start.xy), greaterThanEqual(delta, vec2(0.0))) * stride;
    float enter = 0.0;
    wall = vec2(0.0);
    cell = ivec2(floor(start.xy));
    while (enter < limit) {
        ivec2 pixel = tile.xy + reliefCell(cell, tile.zw);
        float depth = 1.0 - texelFetch(normals, pixel, mip).a;
        float leave = min(edge.x, edge.y);
        if (shadow) {
            float cover = start.z - enter - depth;
            if (cover > 1e-6) {
                hit = vec3(0.0, 0.0, cover);
                return true;
            }
        } else if (depth <= leave) {
            if (depth >= enter) wall = vec2(0.0);
            float hit_depth = max(enter, depth);
            hit = vec3(start.xy + delta * hit_depth, hit_depth);
            return true;
        }
        bvec2 axes = lessThanEqual(edge, vec2(leave));
        ivec2 stepCell = ivec2(axes) * stepDir;
        cell += stepCell;
        wall = -vec2(stepCell);
        edge += mix(vec2(0.0), stride, axes);
        enter = leave;
    }
    return false;
}

vec2 relief(vec2 surface_uv, mat3 tbn, vec2 dx, vec2 dy, out vec3 side, out float visibility, out float pomDist) {
    side = vec3(0.0);
    visibility = 1.0;
    pomDist = 0.0;
    if (isFoliage(material_id) || dot(tbn[0], tbn[0]) < 0.5) return surface_uv;
    vec3 tangent_view = (pos_relative_to_camera - gbufferModelViewInverse[3].xyz) * tbn;
    if (tangent_view.z >= 0.0) return surface_uv;
    vec2 size = vec2(textureSize(normals, 0));
    ivec2 first_texel = max(ivec2(0), ivec2(round((block_texture_center_uv - block_texture_half_size_uv) * size)));
    ivec2 texel_limit =
        min(ivec2(size), ivec2(round((block_texture_center_uv + block_texture_half_size_uv) * size)));
    ivec2 extent = texel_limit - first_texel;
    if (any(lessThanEqual(extent, ivec2(0)))) return surface_uv;

    // A pixel can cover many atlas texels while the relief is still
    // clearly resolved. Change the sampling grid, never the height scale.
    vec2 texel_gradient_x = dx * size, texel_gradient_y = dy * size;
    float area = abs(texel_gradient_x.x * texel_gradient_y.y - texel_gradient_x.y * texel_gradient_y.x);
    int aligned = findLSB(first_texel.x | first_texel.y | extent.x | extent.y);
    int mip = min(int(0.5 * log2(max(1.0, area))), min(aligned, textureQueryLevels(normals) - 1));
    ivec4 tile = ivec4(first_texel, extent) >> mip;
    vec2 mip_position = (surface_uv * size - vec2(first_texel)) * exp2(-float(mip));
    vec2 slope = KV_HEIGHT * tangent_view.xy;
    // The visible face spans one sprite, even at grazing incidence.
    float denom = max(-tangent_view.z, max(abs(slope.x), abs(slope.y)));
    slope /= denom;
    vec3 hit;
    vec2 wall;
    ivec2 cell;
    if (!traceRelief(tile, mip, vec3(mip_position, 0.0), slope * vec2(tile.zw), 1.000001, false, hit, wall, cell))
        return surface_uv;
    pomDist = hit.z * KV_HEIGHT * length(tangent_view) / denom;

    vec2 coord = vec2(reliefCell(cell, tile.zw)) + 0.5;
    if (any(notEqual(wall, vec2(0.0)))) side = normalize(tbn * vec3(wall, 0.0));
    vec3 light = keyDir() * tbn;
    if (light.z > 0.0 && hit.z > 0.0) {
        vec2 sun = KV_HEIGHT * light.xy / light.z;
        if (KV_PARALLAX_SHADOW > 0.0) {
            float floorVis = clamp(1.0 - 0.68 * KV_PARALLAX_SHADOW, 0.0, 1.0);
            if (dot(wall, sun) < 0.0)
                visibility = floorVis;
            else {
                hit.xy += wall * 1e-4;
                float reach = min(hit.z, 1.0 / max(1e-7, max(abs(sun.x), abs(sun.y))));
                vec3 blocker;
                if (traceRelief(tile, mip, hit, sun * vec2(tile.zw), reach, true, blocker, wall, cell))
                    visibility = mix(floorVis, 1.0, exp(-blocker.z * 6.0));
            }
        }
    }
    return (vec2(tile.xy) + coord) / vec2(textureSize(normals, mip));
}
