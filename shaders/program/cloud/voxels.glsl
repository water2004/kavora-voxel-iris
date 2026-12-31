#include "/lib/core/procedural_seed.glsl"
#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_bounds.glsl"
#include "/lib/cloud/front.glsl"
uniform sampler3D thermals, thermal1, thermal2, thermal3;
// Four mip levels are supplied separately because Iris raw textures have one level.
vec4 sample_template(vec3 atlas_uv, float level) {
    if (level <= 0.0) return textureLod(thermals, atlas_uv, 0.0);
    if (level < 1.0) return mix(textureLod(thermals, atlas_uv, 0.0), textureLod(thermal1, atlas_uv, 0.0), level);
    if (level < 2.0)
        return mix(textureLod(thermal1, atlas_uv, 0.0), textureLod(thermal2, atlas_uv, 0.0), level - 1.0);
    if (level < 3.0)
        return mix(textureLod(thermal2, atlas_uv, 0.0), textureLod(thermal3, atlas_uv, 0.0), level - 2.0);
    return textureLod(thermal3, atlas_uv, 0.0);
}
#ifdef OUTER
#include "/lib/core/bindings.glsl"
layout(std430, binding = KV_BIND_CONVECTION) writeonly buffer RemoteConvection {
    uint remote_convection[];
};
const float HEIGHT_SCALE = outer_height_stride;
#else
const float HEIGHT_SCALE = 1.0;
layout(rgba8) uniform writeonly image3D structureOut;
layout(r8) uniform writeonly image3D insideOut;
#endif

uint plume_key(ivec2 cell, int shift) {
    uvec2 id = uvec2(cell);
    return mix_seed(id.x * 0x9e3779b9u + id.y * 0xb5297a4du + uint(shift) * 193357u + cloud_seed);
}

// Template ranges and maximum rise come from the bake. Placement stays here
// so changing the spacing or condensation thresholds never requires a rebake.
struct CloudFamily {
    CloudTemplates templates;
    int spacing_shift;  // log2 of the spacing in blocks
    vec2 scale_range;
    vec2 moisture_range;
};

const int SMALL_CUMULUS = 0;
const int STRATOCUMULUS = 1;
const int DEEP_CUMULUS = 2;
const CloudFamily families[3] = CloudFamily[3](
    CloudFamily(SMALL_CUMULUS_TEMPLATES, 9, vec2(0.72, 1.10), vec2(0.34, 0.70)),
    CloudFamily(STRATOCUMULUS_TEMPLATES, 10, vec2(0.87, 1.18), vec2(0.41, 0.69)),
    CloudFamily(DEEP_CUMULUS_TEMPLATES, 11, vec2(0.81, 1.17), vec2(0.215, 0.49))
);

struct Formation {
    vec3 tile;          // atlas coordinates in whole tiles, XZY
    vec3 size;          // XZY dimensions in metres after scaling
    float floor_height;
    float depth_scale;
    float angle;
    float onset;        // moisture required at mid-height
    bool mirror;
};

// Sample the advected front at the launch site. Each plume keeps the same
// shape as the clipmap moves. Live humidity controls how much of it condenses.
Formation place_formation(int kind, ivec2 site, vec2 jitter, uint key, vec4 placement) {
    CloudFamily family = families[kind];
    int spacing = 1 << family.spacing_shift;
    ivec2 centre = site * spacing + spacing / 2;
    vec2 offset = vec2(centre & 65535) + jitter * float(spacing);
    WeatherFront front = sample_front(offset / 65536.0 + weather_seed_offset().yx);
    float humidity = smoothstep(0.14, 0.76, front.humidity);
    float lift = smoothstep(0.16, 0.78, front.lift);
    vec4 variation = unpackUnorm4x8(mix_seed(key ^ 0x3c6ef372u));
    float base = mix(330.0, 216.0, humidity) + 29.0 * (variation.x - 0.5) + KV_CUMULUS_ALTITUDE;
    float onset = mix(family.moisture_range.x, family.moisture_range.y, placement.z);
    float spread;
    if (kind == SMALL_CUMULUS) {
        // Weak lift aligns shallow thermals along the rising part of a roll.
        float roll = (smoothstep(-0.48, 0.48, front.turbulence.x) - 0.5) * (1.0 - lift);
        onset -= 0.36 * roll;
        spread = mix(0.68, 3.05, lift);
    } else if (kind == DEEP_CUMULUS) {
        onset += 0.18 * (0.5 - lift);
        spread = 4.73;
    } else {
        onset += 0.34 * (lift - 0.5);
        spread = 1.31;
    }

    // Multiply before shifting so non-power-of-two ranges sample evenly.
    int choice = int(mix_seed(key ^ 0xb3f661d9u) >> 16);
    int asset = family.templates.first + ((choice * family.templates.count) >> 16);
    vec4 box = CLOUD_BOX[asset];
    vec3 tile = vec3(asset & 3, (asset >> 2) & 3, asset >> 4);
    float scale = mix(family.scale_range.x, family.scale_range.y, placement.w);
    float aspect = kind == STRATOCUMULUS ? 1.0 : mix(0.54, 1.0, 0.65 * lift + 0.35 * variation.z);
    float headroom = CLOUD_BASE + CLOUD_EXTENT - base;
    float vertical_scale = min(scale * aspect, headroom / (box.z - box.w));
    float angle = atan(CLOUD_WIND.y, CLOUD_WIND.x) + (variation.y - 0.5) * spread;
    vec3 size = vec3(box.xy * scale, box.z * vertical_scale);
    return Formation(tile, size, base - box.w * vertical_scale, vertical_scale, angle, onset, variation.w < 0.5);
}

// Overlapping formations fill the same air. Only additional volume
// needs to wait for a later condensation threshold. The integral of
// max(A*step(a,h), B*step(b,h)) over humidity h gives the equivalent
// onset below. A later, smaller cloud cannot dry out a larger one.
vec4 merge_formation(vec4 previous, vec4 cloud) {
    if (previous.r == 0.0) return cloud;
    vec4 core = previous.r > cloud.r ? previous : cloud;
    vec4 overlap = previous.r > cloud.r ? cloud : previous;
    float fraction = overlap.r / core.r;
    float onset = core.w - fraction * max(0.0, core.w - overlap.w);
    vec2 water_kind = (core.gb + fraction * overlap.gb) / (1.0 + fraction * fraction);
    return vec4(core.r, water_kind, onset);
}

// A 3 x 3 neighbourhood covers the full horizontal diagonal plus centre jitter.
// Both grids stamp the same formations, sampled at their own heights and pitches.
void stamp_family(ivec2 block, int kind, int first, int level, inout vec4 field[cloud_slices_per_task],
                  inout float inside[cloud_slices_per_task]) {
    CloudFamily family = families[kind];
    float bottom = cloud_altitude((float(first) + 0.5) * HEIGHT_SCALE);
    float top = cloud_altitude((float(first) + float(cloud_slices_per_task) - 0.5) * HEIGHT_SCALE);
    float ceiling = 350.0 + KV_CUMULUS_ALTITUDE + family.templates.max_rise * family.scale_range.y;
    if (bottom > ceiling) return;

    int spacing = 1 << family.spacing_shift;
    ivec2 cell = block >> family.spacing_shift;
    vec2 point = vec2(block & (spacing - 1)) - 0.5 * float(spacing);
    for (int offset_z = -1; offset_z <= 1; offset_z++)
        for (int offset_x = -1; offset_x <= 1; offset_x++) {
            ivec2 offset = ivec2(offset_x, offset_z);
            ivec2 site = cell + offset;
            uint key = plume_key(site, family.spacing_shift);
            vec4 placement = unpackUnorm4x8(key);
            vec2 jitter = 0.73 * (placement.xy - 0.5);
            vec2 local_position = point - float(spacing) * (vec2(offset) + jitter);
            if (dot(local_position, local_position) > 1.24 * float(spacing * spacing)) continue;
            Formation plume = place_formation(kind, site, jitter, key, placement);
            if (top <= plume.floor_height || bottom >= plume.floor_height + plume.size.z) continue;

            vec2 axis = vec2(cos(plume.angle), sin(plume.angle));
            mat2 to_template = mat2(axis.x, -axis.y, axis.y, axis.x);
            vec2 uv = to_template * local_position / plume.size.xy;
            vec2 shear = vec2(0.0);
            if (kind == DEEP_CUMULUS) {
                // Even the most tilted crown must fit inside the 3 x 3 search.
                float room = 1.11 * float(spacing) - 0.5 * length(plume.size.xy);
                float reach = min(max(room, 0.0), plume.size.z * mix(0.08, 0.23, placement.x));
                shear = to_template * normalize(CLOUD_WIND) * reach / plume.size.xy;
            }
            if (any(greaterThanEqual(abs(uv - 0.5 * shear), 0.5 + 0.5 * abs(shear)))) continue;

            // Half a texel at the coarsest mip keeps every trilinear tap inside this tile.
            const vec3 tile_size = vec3(96.0, 64.0, 96.0);
            const vec3 inset = 4.0 / tile_size;
            vec2 texels_per_block = tile_size.xy / plume.size.xy;
            float footprint = cloud_grid_offsets[level].z * max(texels_per_block.x, texels_per_block.y);
            float lod = clamp(log2(0.76 * footprint), 0.0, 3.0);
            for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
                float altitude = cloud_altitude((float(first + slice_index) + 0.5) * HEIGHT_SCALE);
                float height = (altitude - plume.floor_height) / plume.size.z;
                if (height <= 0.0 || height >= 1.0) continue;
                vec2 section = uv;
                if (kind == DEEP_CUMULUS) {
                    float crown = smoothstep(0.12, 0.95, height);
                    section -= shear * (crown * crown);
                    if (max(abs(section.x), abs(section.y)) >= 0.5) continue;
                }
                if (plume.mirror) section.y = -section.y;
                vec3 local_uv = clamp(vec3(section + 0.5, height), inset, 1.0 - inset);
                vec4 voxel = sample_template((plume.tile + local_uv) / vec3(4.0, 4.0, 2.0), lod);
                if (voxel.r < 0.002) continue;
                inside[slice_index] = max(inside[slice_index], voxel.a * plume.depth_scale);
                // Water and erosion type already include the density profile.
                float onset = plume.onset + 0.10 * (height - 0.45);
                field[slice_index] = merge_formation(field[slice_index], vec4(voxel.rgb, onset));
            }
        }
}

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
#ifdef OUTER
    if (!is_new_outer_column(id.xy)) return;
    int level = outer_level;
    int first = id.z * cloud_slices_per_task;
    ivec2 cell = outer_column(id.xy);
    ivec2 block = outer_column_center(cell);
#else
    int level = id.z / cloud_tasks_per_column;
    if (!is_new_cloud_column(id.xy, level)) return; // group uniform by eight-cell alignment
    int first = (id.z % cloud_tasks_per_column) * cloud_slices_per_task;
    ivec2 cell = cloud_column(level, id.xy);
    ivec2 block = cloud_column_center(cell, level);
#endif
    // Only newly exposed columns reach this point. Each invocation owns eight levels.
    vec4 field[cloud_slices_per_task];
    float inside[cloud_slices_per_task];
    for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
        field[slice_index] = vec4(0.0);
        inside[slice_index] = 0.0;
    }
    stamp_family(block, STRATOCUMULUS, first, level, field, inside);
    stamp_family(block, DEEP_CUMULUS, first, level, field, inside);
    stamp_family(block, SMALL_CUMULUS, first, level, field, inside);
    // Both grids fetch these cells without filtering. Store the threshold
    // directly so faint cloud edges retain the same precision as the core.
    for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
#ifdef OUTER
        ivec3 texel = ivec3(wrapped_outer_column(cell), first + slice_index);
        remote_convection[convection_index(texel)] = packUnorm4x8(field[slice_index]);
#else
        ivec3 texel = cloud_material_texel(level, cell, first + slice_index);
        imageStore(insideOut, texel, vec4(inside[slice_index]));
        imageStore(structureOut, texel, field[slice_index]);
#endif
    }
}
