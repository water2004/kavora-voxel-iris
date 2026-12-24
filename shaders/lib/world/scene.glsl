#ifndef KV_OPTICAL_SCENE
#define KV_OPTICAL_SCENE
#include "/lib/world/detail.glsl"
#include "/lib/sky/climate.glsl"
uniform usampler3D voxelScene, voxelBounds;
uvec2 worldLoad(ivec3 cell) {
    if (!worldContains(cell)) return uvec2(0u, 0xffffffffu);
    return uvec2(texelFetch(voxelScene, cell, 0).r, texelFetch(voxelBounds, cell, 0).r);
}

uint worldKind(uvec2 voxel) {
    if (voxel.x == 0u) return voxel.y == 0xffffffffu ? KV_UNKNOWN : KV_AIR;
    int id = cellId(voxel.x);
    if (id == MAT_WATER) return KV_WATER;
    if (id == MAT_LEAVES) return KV_LEAVES;
    if (isGlassBlock(id)) return KV_GLASS;
    if (id == MAT_FOLIAGE || coral(id)) return KV_THIN;
    uvec3 axes = modelAxes(voxel);
    ivec3 span = findMSB(axes) - findLSB(axes);
    if (all(greaterThan(axes, uvec3(0u)))) {
        if (any(equal(span, ivec3(0))) && int(span.x < 8) + int(span.y < 8) + int(span.z < 8) >= 2) return KV_THIN;
        if (all(greaterThan(span, ivec3(0))) && any(lessThan(span, ivec3(8))))
            return cellGlow(voxel.x) > 0.0 && max(span.x, span.z) <= 3 ? KV_THIN : KV_PARTIAL;
    }
    // A composite shape may reach every outer plane without filling the block.
    return detailed_block_shadows && has_detail(voxel) ? KV_PARTIAL : KV_SOLID;
}

float worldEmission(uvec2 voxel) {
    return cellGlow(voxel.x);
}

vec3 emitter_tint(uint packed_cell) {
    int id = cellId(packed_cell);
    return useSpriteColour(id) ? spriteTint(cellColor(packed_cell)) : lampFlux(id);
}

vec3 worldAlbedo(uvec2 voxel) {
    return cellColor(voxel.x);
}

float skyAccess(uvec2 voxel) {
    if (is_end) return 1.0;
    if (is_nether) return 0.0;
    if (voxel.x == 0u) return 1.0;
    return captured_sky_light(voxel);
}

bool model_hit(uint handle, uint bounds, vec3 local_origin, vec3 inverse_direction, float enter, float leave,
               out vec3 hit_normal, out float hit_distance) {
    uvec3 axis_masks = unpack_model_axes(bounds);
    // The coarse bounds round to the nearest eighth. Expand by one mask
    // texel for detailed cells so rounding cannot remove a thin edge.
    float margin = handle == 0u ? 0.0 : 1.0 / 16.0;
    vec3 lower_plane_distances = (vec3(findLSB(axis_masks)) * 0.125 - margin - local_origin) * inverse_direction;
    vec3 upper_plane_distances = (vec3(findMSB(axis_masks)) * 0.125 + margin - local_origin) * inverse_direction;
    vec3 low = min(lower_plane_distances, upper_plane_distances),
         high = max(lower_plane_distances, upper_plane_distances);
    hit_distance = max(low.x, max(low.y, low.z));
    hit_normal = -sign(inverse_direction) * vec3(equal(low, vec3(hit_distance)));
    float start = max(enter, hit_distance);
    float stop = min(leave, min(high.x, min(high.y, high.z)));
    if (stop <= start) return false;
    if (!detailed_block_shadows || handle == 0u) return true;
    return detail_hit(handle, local_origin, inverse_direction, start, stop, hit_normal, hit_distance);
}

bool shapeHit(ivec3 cell, uvec2 voxel, vec3 local_origin, vec3 inverse_direction, float enter, float leave,
              out vec3 hit_normal, out float hit_distance) {
    uint handle = detailed_block_shadows ? shadow_handle(directory[shape_cell(cell)]) : 0u;
    return model_hit(handle, voxel.y, local_origin, inverse_direction, enter, leave, hit_normal, hit_distance);
}

bool shapeHit(ivec3 cell, uvec2 voxel, vec3 local_origin, vec3 inverse_direction, float enter, float leave,
              out vec3 hit_normal) {
    float hit_distance;
    return shapeHit(cell, voxel, local_origin, inverse_direction, enter, leave, hit_normal, hit_distance);
}

float probeOpening(uvec2 voxel, uint kind, int face) {
    if (kind != KV_PARTIAL) return 1.0;
    uvec3 axis_masks = modelAxes(voxel);
    vec3 span = vec3(findMSB(axis_masks) - findLSB(axis_masks)) * 0.125;
    int axis = face >> 1;
    return 1.0 - span[(axis + 1) % 3] * span[(axis + 2) % 3];
}

vec3 glassTransmission(uvec2 voxel) {
    return transmission(voxel.x);
}

// Transmission on a finite interval ending in a source. Only the
// emitter itself is excluded. A wall in the preceding cell is tested.
vec3 lampSegment(vec3 ray_origin, vec3 delta, ivec3 target) {
    ivec3 cell = ivec3(floor(ray_origin)), stepDir = ivec3(sign(delta));
    vec3 inverse_delta =
        mix(vec3(-1.0), vec3(1.0), greaterThanEqual(delta, vec3(0.0))) / max(abs(delta), vec3(0.000001));
    vec3 stride = abs(inverse_delta);
    vec3 next = (vec3(cell + max(stepDir, ivec3(0))) - ray_origin) * inverse_delta;
    vec3 transmittance = vec3(1.0);
    float entry_fraction = 0.0;
    for (int crossing = 0; crossing < 27 && cell != target; crossing++) {
        float exit_fraction = min(1.0, min(next.x, min(next.y, next.z)));
        uint record = blocker_at(cell);
        uint kind = record >> shadow_shift;
        if (kind == shadow_solid) return vec3(0.0);
        if (kind == shadow_box || kind == shadow_mask) {
            uint handle = shadow_handle(record);
            uint axes = handle == 0u ? record : texelFetch(voxelBounds, cell, 0).r;
            vec3 hit_normal;
            float hit_distance;
            if (model_hit(handle, axes, ray_origin - vec3(cell), inverse_delta, entry_fraction, exit_fraction,
                          hit_normal, hit_distance)) return vec3(0.0);
        } else if (kind == shadow_water)
            transmittance *= exp(-waterAttenuation(viewerClimate()) * ((exit_fraction - entry_fraction) * length(delta)));
        else if (kind == shadow_filter)
            transmittance *= transmission(record & shadow_payload);
        if (exit_fraction >= 1.0) break;
        ivec3 stepMask = ivec3(lessThanEqual(next, vec3(exit_fraction)));
        cell += stepMask * stepDir;
        next += vec3(stepMask) * stride;
        entry_fraction = exit_fraction;
    }
    return transmittance;
}
#endif
