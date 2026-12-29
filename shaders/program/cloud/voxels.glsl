#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_bounds.glsl"
uniform sampler3D thermals, thermal1, thermal2, thermal3;
// Four mip levels are supplied separately because Iris raw textures have one level.
vec4 thermalField(vec3 atlas_uv, float level) {
    if (level <= 0.0) return textureLod(thermals, atlas_uv, 0.0);
    if (level < 1.0) return mix(textureLod(thermals, atlas_uv, 0.0), textureLod(thermal1, atlas_uv, 0.0), level);
    if (level < 2.0)
        return mix(textureLod(thermal1, atlas_uv, 0.0), textureLod(thermal2, atlas_uv, 0.0), level - 1.0);
    if (level < 3.0)
        return mix(textureLod(thermal2, atlas_uv, 0.0), textureLod(thermal3, atlas_uv, 0.0), level - 2.0);
    return textureLod(thermal3, atlas_uv, 0.0);
}
#ifdef OUTER
#include "/lib/core/storage.glsl"
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_CONVECTION) writeonly buffer RemoteConvection {
    uint remoteData[];
};
const float HEIGHT_SCALE = 8.0;
#else
const float HEIGHT_SCALE = 1.0;
layout(rgba8) uniform writeonly image3D structureOut;
layout(r8) uniform writeonly image3D insideOut;
#endif

// One thread per column, eight levels at a time. Only entering
// bricks evaluate the fluid templates.

uint randomBits(uint hash_bits) {
    hash_bits ^= hash_bits >> 16;
    hash_bits *= 0x7feb352du;
    hash_bits ^= hash_bits >> 15;
    hash_bits *= 0x846ca68bu;
    return hash_bits ^ (hash_bits >> 16);
}

vec4 random4(uint key) {
    return vec4((uvec4(key) >> uvec4(0, 8, 16, 24)) & 255u) / 255.0;
}

uint plume_key(ivec2 cell, int shift) {
    uvec2 id = uvec2(cell);
    return randomBits(id.x * 0x9e3779b9u + id.y * 0xb5297a4du + uint(shift) * 193357u + cloudSeed);
}

// One globally deterministic placement per power-of-two cell, with
// independent seed streams for each family. The full horizontal diagonal
// plus centre jitter fits inside the explicitly visited 3 by 3 patch.
void bank(ivec2 column_cell, int shift, int first, int level, inout vec4 field[cloud_slices_per_task],
          inout float inside[cloud_slices_per_task]) {
    int period = 1 << shift;
    ivec2 cell = column_cell >> shift;
    vec2 point = vec2(column_cell & (period - 1)) - 0.5 * float(period);
    float bottom = cloudHeight((float(first) + 0.5) * HEIGHT_SCALE);
    float top = cloudHeight((float(first) + (float(cloud_slices_per_task) - 0.5)) * HEIGHT_SCALE);
    int family = shift - 9;
    if (family == 0 && bottom > 560.0 + KV_CUMULUS_ALTITUDE) return;
    if (family == 1 && bottom > 1500.0 + KV_CUMULUS_ALTITUDE) return;
    if (family == 2 && bottom > 2200.0 + KV_CUMULUS_ALTITUDE) return;
    // Low cumulus forms streets. In taller plumes the upper flow
    // carries the crown downwind while the condensation base stays put.
    bool street = family == 1;
    bool tower = family >= 2;
    const vec4 minScale = vec4(0.81, 0.88, 0.86, 0.80);
    const vec4 maxScale = vec4(1.04, 1.31, 1.16, 1.11);
    const vec4 minBase = vec4(151.0, 238.0, 264.0, 232.0);
    const vec4 maxBase = vec4(238.0, 365.0, 392.0, 330.0);
    const vec4 minMoist = vec4(0.46, 0.14, 0.25, 0.44);
    const vec4 maxMoist = vec4(0.84, 0.57, 0.78, 0.90);
    for (int offset_y = -1; offset_y <= 1; offset_y++)
        for (int offset_x = -1; offset_x <= 1; offset_x++) {
            ivec2 offset = ivec2(offset_x, offset_y);
            ivec2 location = cell + offset;
            uint key = plume_key(location, shift);
            vec4 placement_random = random4(key);
            vec2 jitter = (street ? 255.0 / 256.0 : 0.73) * (placement_random.xy - 0.5);
            vec2 local_position = point - float(period) * (vec2(offset) + jitter);
            if (dot(local_position, local_position) > 1.24 * float(period * period)) continue;
            vec4 shape_random = random4(randomBits(key ^ 0x3c6ef372u));
            float angle = 0.34906585 + (shape_random.y - 0.5) * (family == 3 ? 1.31 : 4.73);
            float spread = 0.0;
            if (street) {
                // Share the local inversion and wind with the parent
                // cell, but not its position. Pulling the centres together
                // would imprint a coarser square grid on the cloud field.
                uint parent_key = plume_key(location >> 1, shift + 1);
                vec4 parent = random4(parent_key);
                vec4 parent_shape = random4(randomBits(parent_key ^ 0x3c6ef372u));
                placement_random.z = mix(placement_random.z, parent.z, 0.23);
                shape_random.x = mix(shape_random.x, parent_shape.x, 0.49);
                angle = 0.34906585 + (shape_random.y - 0.5) + 1.24 * (parent_shape.y - 0.5);
                spread = parent.w;
            }
            float base = mix(minBase[family], maxBase[family], shape_random.x) + KV_CUMULUS_ALTITUDE;
            int asset = family * 8 + int(randomBits(key ^ 0xb3f661d9u) >> 29);
            vec4 box = CLOUD_BOX[asset];
            float scale = mix(minScale[family], maxScale[family], placement_random.w);
            scale = min(scale, (CLOUD_BASE + CLOUD_EXTENT - base - 16.0) / (box.z - box.w));
            box *= scale;
            if (street) {
                box.xy *= vec2(1.27 + 0.57 * spread, 0.91 + 0.23 * shape_random.z);
                // Keep the diagonal inside the search radius, even at
                // maximal jitter and for oblique orientations.
                float room = min(1.11, 1.495 - max(abs(jitter.x), abs(jitter.y)));
                box.xy *= min(1.0, 2.0 * room * float(period) * inversesqrt(dot(box.xy, box.xy)));
                float thickness = 0.90 - 0.13 * spread;
                box.zw *= thickness;
                scale *= thickness;
            }
            float floorY = base - box.w;
            if (top <= floorY || bottom >= floorY + box.z) continue;
            vec2 axis = vec2(cos(angle), sin(angle));
            mat2 to_template = mat2(axis.x, -axis.y, axis.y, axis.x);
            vec2 uv = to_template * local_position / box.xy;
            vec2 shear = vec2(0.0);
            if (tower) {
                // Budget the largest displacement against the same 3x3
                // search used by every cascade, including the far atlas.
                float room = 1.11 * float(period) - 0.5 * length(box.xy);
                float reach = min(max(room, 0.0), box.z * mix(0.16, 0.39, placement_random.x));
                shear = to_template * normalize(CLOUD_WIND) * reach / box.xy;
            }
            if (any(greaterThanEqual(abs(uv - 0.5 * shear), 0.5 + 0.5 * abs(shear)))) continue;
            float threshold = mix(minMoist[family], maxMoist[family], placement_random.z);
            vec3 tile = vec3(asset & 3, (asset >> 2) & 3, asset >> 4);
            // Account for the horizontal sample footprint before resampling
            // distant stamps. Keep trilinear taps inside this stamp at all mips.
            float lod = clamp(log2(0.76 * cloudResidual[level].z * max(96.0 / box.x, 64.0 / box.y)), 0.0, 3.0);
            vec3 safe = vec3(4.0 / 96.0, 4.0 / 64.0, 4.0 / 96.0);
            for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
                float normalized_height =
                    (cloudHeight((float(first + slice_index) + 0.5) * HEIGHT_SCALE) - floorY) / box.z;
                if (normalized_height <= 0.0 || normalized_height >= 1.0) continue;
                vec2 section = uv;
                if (tower) {
                    float crown = smoothstep(0.12, 0.95, normalized_height);
                    section -= shear * (crown * crown);
                    if (max(abs(section.x), abs(section.y)) >= 0.5) continue;
                }
                if (shape_random.w < 0.5) section.y = -section.y;
                vec3 local_coords = vec3(section + 0.5, normalized_height);
                vec3 atlas_uv = (tile + clamp(local_coords, safe, 1.0 - safe)) * vec3(0.25, 0.25, 0.5);
                vec4 voxel = thermalField(atlas_uv, lod);
                float hull = voxel.r;
                if (hull < 0.002) continue;
                inside[slice_index] = max(inside[slice_index], voxel.a * scale);
                // Each atlas sample already stores P, P*W and P*K. Applying
                // the profile a second time here would remove fine shoulders.
                float height_threshold = threshold + (family > 1 ? 0.13 : 0.08) * (normalized_height - 0.44);
                vec4 cloud = vec4(voxel.rgb, hull * height_threshold);
                vec4 previous_cloud = field[slice_index];
                float combined_density = max(previous_cloud.r, hull)
                                         + 0.19 * min(previous_cloud.r, hull) * (1.0 - max(previous_cloud.r, hull));
                field[slice_index] = (previous_cloud * previous_cloud.r + cloud * hull)
                                     * (combined_density / (previous_cloud.r * previous_cloud.r + hull * hull));
            }
        }
}

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
#ifdef OUTER
    if (!farNew(id.xy)) return;
    int level = 3;
    int first = id.z * cloud_slices_per_task;
    ivec2 cell = farCell(id.xy);
    ivec2 block = farBlock(cell);
#else
    int level = id.z / cloud_tasks_per_column;
    if (!cloudNew(id.xy, level)) return; // group uniform by eight-cell alignment
    int first = (id.z % cloud_tasks_per_column) * cloud_slices_per_task;
    ivec2 cell = cloud_column(level, id.xy);
    ivec2 block = cloudBlock(cell, level);
#endif
    vec4 field[cloud_slices_per_task];
    float inside[cloud_slices_per_task];
    for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
        field[slice_index] = vec4(0.0);
        inside[slice_index] = 0.0;
    }
    bank(block, 10, first, level, field, inside);
    bank(block, 11, first, level, field, inside);
    bank(block, 12, first, level, field, inside);
    bank(block, 9, first, level, field, inside);
    for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
#ifdef OUTER
        remoteData[flatten(ivec3(cell & 511, first + slice_index), ivec2(512))] = packUnorm4x8(field[slice_index]);
#else
        ivec3 texel = cloud_material_texel(level, cell, first + slice_index);
        imageStore(insideOut, texel, vec4(inside[slice_index]));
        imageStore(structureOut, texel, field[slice_index]);
#endif
    }
}
