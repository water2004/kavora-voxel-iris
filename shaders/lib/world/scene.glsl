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
    if (isWater(id)) return KV_WATER;
    // Explicit cutouts take precedence over the base material's volume.
    // Attached faces carry a side mask in place of the three model axes.
    if (thin_cover(cell_class(voxel.x))) return KV_THIN;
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

vec3 water_extinction(int material, vec3 color) {
    return waterAttenuation(viewerClimate()) + KV_WATER_DENSITY * dye_absorption(material, color);
}

// Both a captured cell and its compact geometry record carry the same
// material and color in the low 26 bits.
vec3 voxel_water_extinction(uint record) {
    return water_extinction(cellId(record), cellColor(record));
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
    return captured_sky_light(voxel.y);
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
    uint handle = detailed_block_shadows ? shadow_handle(directory[cell_geometry_address(cell)]) : 0u;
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

// A cell stores transmittance for one block. A ray grazing the edge
// of a pane must approach clear transmission as its path shrinks.
vec3 glass_transmission(uint material, float distance_in_glass) {
    return pow(transmission(material), vec3(distance_in_glass));
}

// Parametric distances work for unit rays and for finite segments whose
// endpoint is t = 1. A parallel axis never crosses a plane, including
// when the ray starts exactly on a grid boundary.
vec3 grid_inverse(vec3 direction) {
    vec3 stride = 1.0 / max(abs(direction), vec3(1e-20));
    return mix(-stride, stride, greaterThanEqual(direction, vec3(0.0)));
}

vec3 first_crossing(vec3 origin, vec3 direction, vec3 inverse_direction) {
    vec3 fraction = fract(origin);
    vec3 gap = mix(fraction, 1.0 - fraction, greaterThanEqual(direction, vec3(0.0)));
    return mix(gap * abs(inverse_direction), vec3(1e30), equal(direction, vec3(0.0)));
}

// Finite visibility query for detailed models, media and uncached beams.
// The target itself is excluded. Cells touching the endpoint have zero length.
vec3 lampSegment(vec3 ray_origin, vec3 delta, ivec3 target, out bool through_water) {
    through_water = false;
    bool wet = false;
    ivec3 cell = ivec3(floor(ray_origin));
    ivec3 step_direction = ivec3(sign(delta));
    vec3 inverse_delta = grid_inverse(delta);
    vec3 next = first_crossing(ray_origin, delta, inverse_delta);
    vec3 transmittance = vec3(1.0);
    float enter = 0.0;
    while (cell != target && enter < 1.0) {
        float leave = min(1.0, min(next.x, min(next.y, next.z)));
        uint record = geometry_at(cell);
        uint kind = leave > enter ? geometry_kind(record) : KV_AIR;
        if (kind == KV_SOLID) return vec3(0.0);
        if (kind == KV_PARTIAL) {
            uint handle = shadow_handle(record);
            uint axes = handle == 0u ? record : texelFetch(voxelBounds, cell, 0).r;
            vec3 hit_normal;
            float hit_distance;
            if (model_hit(handle, axes, ray_origin - vec3(cell), inverse_delta, enter, leave,
                          hit_normal, hit_distance)) return vec3(0.0);
        } else if (kind == KV_WATER) {
            wet = true;
            transmittance *= exp(-voxel_water_extinction(record) * ((leave - enter) * length(delta)));
        } else if (kind == KV_GLASS)
            transmittance *= glass_transmission(record & geometry_payload, (leave - enter) * length(delta));
        else if (kind == KV_LEAVES)
            transmittance *= transmission(record & geometry_payload);
        ivec3 crossed = ivec3(lessThanEqual(next, vec3(leave)));
        cell += crossed * step_direction;
        next += vec3(crossed) * abs(inverse_delta);
        enter = leave;
    }
    // A blocked segment returned above. Its contribution stays zero for
    // every extinction coefficient until a geometry edit changes the path.
    through_water = wet;
    return transmittance;
}

vec3 lampSegment(vec3 ray_origin, vec3 delta, ivec3 target) {
    bool through_water;
    return lampSegment(ray_origin, delta, target, through_water);
}
#endif
