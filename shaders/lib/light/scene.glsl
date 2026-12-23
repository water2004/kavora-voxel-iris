#ifndef KV_OPTICAL_SCENE
#define KV_OPTICAL_SCENE
#include "/lib/core/cell.glsl"
#include "/lib/sky/climate.glsl"
uniform usampler3D voxelScene, voxelBounds;
const uint KV_UNKNOWN = 0u, KV_AIR = 1u, KV_SOLID = 2u, KV_WATER = 3u, KV_LEAVES = 4u, KV_GLASS = 5u,
           KV_PARTIAL = 6u, KV_THIN = 7u;
bool worldContains(ivec3 cell) {
    return resident(cell, extent);
}

uvec2 worldLoad(ivec3 cell) {
    if (!worldContains(cell)) return uvec2(0u, 0xffffffffu);
    return uvec2(texelFetch(voxelScene, cell, 0).r, texelFetch(voxelBounds, cell, 0).r);
}

uvec3 modelAxes(uvec2 voxel) {
    return (uvec3(voxel.y) >> uvec3(0, 9, 18)) & 511u;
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
            return voxel.x >> 28u != 0u && max(span.x, span.z) <= 3 ? KV_THIN : KV_PARTIAL;
    }
    return KV_SOLID;
}

float worldEmission(uvec2 voxel) {
    return cellGlow(voxel.x);
}

vec3 worldTint(uvec2 voxel) {
    int id = cellId(voxel.x);
    return useSpriteColour(id) ? spriteTint(cellColor(voxel.x)) : lampFlux(id);
}

vec3 worldAlbedo(uvec2 voxel) {
    return cellColor(voxel.x);
}

float skyAccess(uvec2 voxel) {
    if (is_end) return 1.0;
    if (is_nether) return 0.0;
    if (voxel.x == 0u) return 1.0;
    return float(max(0, findMSB(voxel.y >> 27u))) * 0.25;
}

bool shapeHit(uvec2 voxel, vec3 local_origin, vec3 inverse_direction, float enter, float leave, out vec3 hit_normal,
              out float hit_distance) {
    uvec3 axis_masks = modelAxes(voxel);
    vec3 lower_plane_distances = (vec3(findLSB(axis_masks)) * 0.125 - local_origin) * inverse_direction;
    vec3 upper_plane_distances = (vec3(findMSB(axis_masks)) * 0.125 - local_origin) * inverse_direction;
    vec3 low = min(lower_plane_distances, upper_plane_distances),
         high = max(lower_plane_distances, upper_plane_distances);
    hit_distance = max(low.x, max(low.y, low.z));
    hit_normal = -sign(inverse_direction) * vec3(equal(low, vec3(hit_distance)));
    return min(leave, min(high.x, min(high.y, high.z))) > max(enter, hit_distance);
}

bool shapeHit(uvec2 voxel, vec3 local_origin, vec3 inverse_direction, float enter, float leave,
              out vec3 hit_normal) {
    float hit_distance;
    return shapeHit(voxel, local_origin, inverse_direction, enter, leave, hit_normal, hit_distance);
}

float probeOpening(uvec2 voxel, int face) {
    if (worldKind(voxel) != KV_PARTIAL) return 1.0;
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
        uvec2 voxel = worldLoad(cell);
        uint kind = worldKind(voxel);
        if (kind == KV_SOLID) return vec3(0.0);
        if (kind == KV_PARTIAL) {
            vec3 hit_normal;
            if (shapeHit(voxel, ray_origin - vec3(cell), inverse_delta, entry_fraction, exit_fraction, hit_normal))
                return vec3(0.0);
        } else if (kind == KV_WATER)
            transmittance *=
                exp(-waterAttenuation(viewerClimate()) * ((exit_fraction - entry_fraction) * length(delta)));
        else if (kind == KV_GLASS || kind == KV_LEAVES)
            transmittance *= transmission(voxel.x);
        if (exit_fraction >= 1.0) break;
        ivec3 stepMask = ivec3(lessThanEqual(next, vec3(exit_fraction)));
        cell += stepMask * stepDir;
        next += vec3(stepMask) * stride;
        entry_fraction = exit_fraction;
    }
    return transmittance;
}
#endif
