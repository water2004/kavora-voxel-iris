#ifndef KV_OPTICAL_SCENE
#define KV_OPTICAL_SCENE
#include "/lib/world/detail.glsl"
#include "/lib/sky/climate.glsl"
uniform usampler3D voxelScene, voxelBounds;

// The first word holds the material, the second geometry and skylight.
// An uncaptured cell must stay distinct from known, empty air.
uvec2 load_voxel(ivec3 cell) {
    if (!in_voxel_window(cell)) return uvec2(0u, 0xffffffffu);
    return uvec2(texelFetch(voxelScene, cell, 0).r, texelFetch(voxelBounds, cell, 0).r);
}

uint voxel_kind(uvec2 voxel) {
    if (voxel.x == 0u) return voxel.y == 0xffffffffu ? KV_UNKNOWN : KV_AIR;
    int material_id = cell_material(voxel.x);
    if (is_water_material(material_id)) return KV_WATER;
    // Explicit cutouts take precedence over the base material's volume.
    // Attached faces carry a side mask in place of the three model axes.
    if (thin_cover(cell_class(voxel.x))) return KV_THIN;
    if (material_id == MAT_LEAVES) return KV_LEAVES;
    if (is_glass_block(material_id)) return KV_GLASS;
    if (material_id == MAT_FOLIAGE || is_coral(material_id)) return KV_THIN;
    uvec3 axes = unpack_model_axes(voxel.y);
    ivec3 span = findMSB(axes) - findLSB(axes);
    if (all(greaterThan(axes, uvec3(0u)))) {
        int partial_axes = int(span.x < 8) + int(span.y < 8) + int(span.z < 8);
        if (any(equal(span, ivec3(0))) && partial_axes >= 2) return KV_THIN;
        if (all(greaterThan(span, ivec3(0))) && any(lessThan(span, ivec3(8))))
            return cell_light_fraction(voxel.x) > 0.0 && max(span.x, span.z) <= 3 ? KV_THIN : KV_PARTIAL;
    }
    // A composite shape may reach every outer plane without filling the block.
    return detailed_block_shadows && has_detail(voxel) ? KV_PARTIAL : KV_SOLID;
}

vec3 water_extinction(int material, vec3 color) {
    return biome_water_extinction(viewer_climate()) + KV_WATER_DENSITY * dye_absorption(material, color);
}

// Both a captured cell and its compact geometry record carry the same
// material and color in the low 26 bits.
vec3 voxel_water_extinction(uint record) {
    return water_extinction(cell_material(record), cell_color(record));
}

float voxel_sky_access(uvec2 voxel) {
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

// GI already has the captured voxel. Only the mask handle can require
// another read. A coarse-only configuration never needs the directory.
bool voxel_shape_hit(ivec3 cell, uvec2 voxel, vec3 local_origin, vec3 inverse_direction, float enter, float leave,
                     out vec3 hit_normal) {
    uint handle = detailed_block_shadows ? shadow_handle(directory[cell_geometry_address(cell)]) : 0u;
    float hit_distance;
    return model_hit(handle, voxel.y, local_origin, inverse_direction, enter, leave, hit_normal, hit_distance);
}

// Segment and contact queries already hold a KV_PARTIAL record. Its
// payload contains the bounds unless a detailed mask occupies those bits.
bool partial_cell_blocks(uint record, ivec3 cell, vec3 local_origin, vec3 inverse_direction, float enter, float leave) {
    uint handle = detailed_block_shadows ? shadow_handle(record) : 0u;
    uint bounds = handle == 0u ? record : texelFetch(voxelBounds, cell, 0).r;
    vec3 hit_normal;
    float hit_distance;
    return model_hit(handle, bounds, local_origin, inverse_direction, enter, leave, hit_normal, hit_distance);
}

float probe_face_opening(uvec2 voxel, uint kind, int face) {
    if (kind != KV_PARTIAL) return 1.0;
    uvec3 axis_masks = unpack_model_axes(voxel.y);
    vec3 span = vec3(findMSB(axis_masks) - findLSB(axis_masks)) * 0.125;
    int axis = face >> 1;
    return 1.0 - span[(axis + 1) % 3] * span[(axis + 2) % 3];
}

// A cell stores transmittance for one block. A ray grazing the edge
// of a pane must approach clear transmission as its path shrinks.
vec3 glass_transmission(uint material, float distance_in_glass) {
    return pow(cell_transmission(material), vec3(distance_in_glass));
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
vec3 lamp_segment_transmission(vec3 ray_origin, vec3 delta, ivec3 target, float clear_fraction,
                               out bool through_water) {
    through_water = false;
    bool wet = false;
    ivec3 cell = ivec3(floor(ray_origin));
    ivec3 step_direction = ivec3(sign(delta));
    vec3 inverse_delta = grid_inverse(delta);
    vec3 next_crossing = first_crossing(ray_origin, delta, inverse_delta);
    if (clear_fraction > 0.0) {
        // Stop just before the first occupied slab. Keep the full ray for
        // model intersections and glass lengths, including at tied crossings.
        vec3 crossed = max(ceil((clear_fraction - next_crossing) * abs(delta)), vec3(0.0));
        cell += ivec3(crossed) * step_direction;
        next_crossing += crossed * abs(inverse_delta);
    }
    vec3 transmittance = vec3(1.0);
    float enter = clear_fraction;
    while (cell != target && enter < 1.0) {
        float leave = min(1.0, min(next_crossing.x, min(next_crossing.y, next_crossing.z)));
        uint record = geometry_at(cell);
        uint kind = leave > enter ? geometry_kind(record) : KV_AIR;
        if (kind == KV_SOLID) return vec3(0.0);
        if (kind == KV_PARTIAL) {
            if (partial_cell_blocks(record, cell, ray_origin - vec3(cell), inverse_delta, enter, leave))
                return vec3(0.0);
        } else if (kind == KV_WATER) {
            wet = true;
            transmittance *= exp(-voxel_water_extinction(record) * ((leave - enter) * length(delta)));
        } else if (kind == KV_GLASS)
            transmittance *= glass_transmission(record & geometry_payload, (leave - enter) * length(delta));
        else if (kind == KV_LEAVES)
            transmittance *= cell_transmission(record & geometry_payload);
        ivec3 crossed = ivec3(lessThanEqual(next_crossing, vec3(leave)));
        cell += crossed * step_direction;
        next_crossing += vec3(crossed) * abs(inverse_delta);
        enter = leave;
    }
    // A blocked segment returned above. Its contribution stays zero for
    // every extinction coefficient until a geometry edit changes the path.
    through_water = wet;
    return transmittance;
}

vec3 lamp_segment_transmission(vec3 ray_origin, vec3 delta, ivec3 target, out bool through_water) {
    return lamp_segment_transmission(ray_origin, delta, target, 0.0, through_water);
}

vec3 lamp_segment_transmission(vec3 ray_origin, vec3 delta, ivec3 target) {
    bool through_water;
    return lamp_segment_transmission(ray_origin, delta, target, through_water);
}
#endif
