#include "/lib/cloud/cloud_grid.glsl"
#include "/lib/cloud/cloud_bounds.glsl"
#include "/lib/cloud/front.glsl"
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
// bricks evaluate the baked cloud formations.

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

// Template ranges and vertical bounds are generated alongside the atlas.
const CloudTemplates cloud_templates[3] = CloudTemplates[3](
    SMALL_CUMULUS_TEMPLATES, STRATOCUMULUS_TEMPLATES, DEEP_CUMULUS_TEMPLATES);
const int SMALL_CUMULUS = 0;
const int STRATOCUMULUS = 1;
const int DEEP_CUMULUS = 2;

// The lifting level and depth belong to an air mass, not a grid square.
// Evaluate at the plume centre in the advected frame. Shape stays fixed
// across clipmap scrolls while the live humidity controls its growth.
vec3 launchConditions(ivec2 site, int spacing, vec2 jitter) {
    ivec2 centre = site * spacing + spacing / 2;
    vec2 offset = vec2(centre & 65535) + jitter * float(spacing);
    vec4 front = sampleWeather(offset / 65536.0 + forecastOrigin().yx);
    float humidity = smoothstep(0.14, 0.76, front.x);
    float lift = smoothstep(0.16, 0.78, front.y);
    // Shallow thermals tend to line up in the rising arm of a roll.
    // Deeper convection breaks up the rows. Anchor the roll at the
    // launch site so it favours whole plumes without cutting them up.
    float roll = (smoothstep(-0.48, 0.48, front.z) - 0.5) * (1.0 - lift);
    return vec3(humidity, lift, roll);
}

// Overlapping formations fill the same air. Only additional volume
// needs to wait for a later condensation threshold. The integral of
// max(A*step(a,h), B*step(b,h)) over humidity h gives the equivalent
// onset below. A later, smaller cloud cannot dry out a larger one.
vec4 mergeCloud(vec4 previous, vec4 cloud) {
    if (previous.r == 0.0) return cloud;
    vec4 core = previous.r > cloud.r ? previous : cloud;
    vec4 overlap = previous.r > cloud.r ? cloud : previous;
    float fraction = overlap.r / core.r;
    float onset = core.w - fraction * max(0.0, core.w - overlap.w);
    vec2 water_kind = (core.gb + fraction * overlap.gb) / (1.0 + fraction * fraction);
    return vec4(core.r, water_kind, onset);
}

// One globally deterministic placement per power-of-two cell, with
// independent seed streams for each family. The full horizontal diagonal
// plus centre jitter fits inside the explicitly visited 3 by 3 patch.
void bank(ivec2 column_cell, int family, int first, int level, inout vec4 field[cloud_slices_per_task],
          inout float inside[cloud_slices_per_task]) {
    const ivec3 spacing_shift = ivec3(9, 10, 11);
    CloudTemplates templates = cloud_templates[family];
    int shift = spacing_shift[family];
    int period = 1 << shift;
    ivec2 cell = column_cell >> shift;
    vec2 point = vec2(column_cell & (period - 1)) - 0.5 * float(period);
    float bottom = cloudHeight((float(first) + 0.5) * HEIGHT_SCALE);
    float top = cloudHeight((float(first) + (float(cloud_slices_per_task) - 0.5)) * HEIGHT_SCALE);
    const vec3 min_scale = vec3(0.72, 0.87, 0.81);
    const vec3 max_scale = vec3(1.10, 1.18, 1.17);
    const vec3 min_moisture = vec3(0.34, 0.41, 0.215);
    const vec3 max_moisture = vec3(0.70, 0.69, 0.49);
    bool shallow = family == SMALL_CUMULUS;
    bool cumulus = shallow || family == DEEP_CUMULUS;
    float wind_angle = atan(CLOUD_WIND.y, CLOUD_WIND.x);
    // Cull vertical runs against the actual asset bounds before the 3x3 walk.
    float ceiling = 350.0 + KV_CUMULUS_ALTITUDE + templates.max_rise * max_scale[family];
    if (bottom > ceiling) return;
    for (int offset_y = -1; offset_y <= 1; offset_y++)
        for (int offset_x = -1; offset_x <= 1; offset_x++) {
            ivec2 offset = ivec2(offset_x, offset_y);
            ivec2 location = cell + offset;
            uint key = plume_key(location, shift);
            vec4 placement_random = random4(key);
            vec2 jitter = 0.73 * (placement_random.xy - 0.5);
            vec2 local_position = point - float(period) * (vec2(offset) + jitter);
            if (dot(local_position, local_position) > 1.24 * float(period * period)) continue;
            vec4 shape_random = random4(randomBits(key ^ 0x3c6ef372u));
            vec3 climate = launchConditions(location, period, jitter);
            float lift = climate.y;
            float base = mix(330.0, 216.0, climate.x) + 29.0 * (shape_random.x - 0.5) + KV_CUMULUS_ALTITUDE;
            float spread = family == DEEP_CUMULUS ? 4.73 : 1.31;
            if (shallow) spread = mix(0.68, 3.05, lift);
            float angle = wind_angle + (shape_random.y - 0.5) * spread;
            // Scale the high 16 bits into any atlas range, including groups of twelve.
            int variant = int(randomBits(key ^ 0xb3f661d9u) >> 16) * templates.count >> 16;
            int asset = templates.first + variant;
            vec4 box = CLOUD_BOX[asset];
            float scale = mix(min_scale[family], max_scale[family], placement_random.w);
            // Stable air spreads the same thermals into low banks. Where
            // the inversion lifts, columns can develop round, taller heads.
            float aspect = cumulus ? mix(0.54, 1.0, 0.65 * lift + 0.35 * shape_random.z) : 1.0;
            float headroom = CLOUD_BASE + CLOUD_EXTENT - base;
            float vertical_scale = min(scale * aspect, headroom / (box.z - box.w));
            box.xy *= scale;
            box.zw *= vertical_scale;
            float tile_floor = base - box.w;
            if (top <= tile_floor || bottom >= tile_floor + box.z) continue;
            vec2 axis = vec2(cos(angle), sin(angle));
            mat2 to_template = mat2(axis.x, -axis.y, axis.y, axis.x);
            vec2 uv = to_template * local_position / box.xy;
            vec2 shear = vec2(0.0);
            if (family == DEEP_CUMULUS) {
                // Budget the largest displacement against the same 3x3
                // search used by every cascade, including the far atlas.
                float room = 1.11 * float(period) - 0.5 * length(box.xy);
                float reach = min(max(room, 0.0), box.z * mix(0.08, 0.23, placement_random.x));
                shear = to_template * normalize(CLOUD_WIND) * reach / box.xy;
            }
            if (any(greaterThanEqual(abs(uv - 0.5 * shear), 0.5 + 0.5 * abs(shear)))) continue;
            float threshold = mix(min_moisture[family], max_moisture[family], placement_random.z);
            if (shallow) threshold -= 0.36 * climate.z;
            if (family == DEEP_CUMULUS) threshold += 0.18 * (0.5 - lift);
            if (family == STRATOCUMULUS) threshold += 0.34 * (lift - 0.5);
            vec3 tile = vec3(asset & 3, (asset >> 2) & 3, asset >> 4);
            // Account for the horizontal sample footprint before resampling
            // distant stamps. Keep trilinear taps inside this stamp at all mips.
            float lod = clamp(log2(0.76 * cloudResidual[level].z * max(96.0 / box.x, 64.0 / box.y)), 0.0, 3.0);
            vec3 safe = vec3(4.0 / 96.0, 4.0 / 64.0, 4.0 / 96.0);
            for (int slice_index = 0; slice_index < cloud_slices_per_task; slice_index++) {
                float normalized_height =
                    (cloudHeight((float(first + slice_index) + 0.5) * HEIGHT_SCALE) - tile_floor) / box.z;
                if (normalized_height <= 0.0 || normalized_height >= 1.0) continue;
                vec2 section = uv;
                if (family == DEEP_CUMULUS) {
                    float crown = smoothstep(0.12, 0.95, normalized_height);
                    section -= shear * (crown * crown);
                    if (max(abs(section.x), abs(section.y)) >= 0.5) continue;
                }
                if (shape_random.w < 0.5) section.y = -section.y;
                vec3 local_coords = vec3(section + 0.5, normalized_height);
                vec3 atlas_uv = (tile + clamp(local_coords, safe, 1.0 - safe)) / vec3(4.0, 4.0, 2.0);
                vec4 voxel = thermalField(atlas_uv, lod);
                float hull = voxel.r;
                if (hull < 0.002) continue;
                inside[slice_index] = max(inside[slice_index], voxel.a * vertical_scale);
                // Each atlas sample already stores P, P*W and P*K. Applying
                // the profile a second time here would remove fine shoulders.
                float height_threshold = threshold + 0.10 * (normalized_height - 0.45);
                field[slice_index] = mergeCloud(field[slice_index], vec4(voxel.rgb, height_threshold));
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
    bank(block, STRATOCUMULUS, first, level, field, inside);
    bank(block, DEEP_CUMULUS, first, level, field, inside);
    bank(block, SMALL_CUMULUS, first, level, field, inside);
    // Both grids fetch these cells without filtering. Store the threshold
    // directly so faint cloud edges retain the same precision as the core.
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
