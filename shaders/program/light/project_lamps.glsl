#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/field.glsl"
#include "/lib/light/lamp_visibility.glsl"
#include "/lib/light/crowding.glsl"

layout(rgba16f) uniform writeonly image2D colorimg18;

uniform sampler2D colortex3;
layout(local_size_x = 16, local_size_y = 16) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);

// Extend receivers along the ray to each visible light face. The same
// face weights, geometry and coloured transmission apply at every range.
shared ivec3 tile_min;
shared ivec3 tile_max;
void include_receiver(vec4 hit, vec2 face) {
    if (hit.w == 0.0) return;
    ivec3 voxel = ivec3(floor(cellSpace(hit.xyz) + octDecode(face) * 0.026));
    atomicMin(tile_min.x, voxel.x);
    atomicMin(tile_min.y, voxel.y);
    atomicMin(tile_min.z, voxel.z);
    atomicMax(tile_max.x, voxel.x);
    atomicMax(tile_max.y, voxel.y);
    atomicMax(tile_max.z, voxel.z);
}

// The world tile already owns a full set of candidate bricks. Intersect
// it with the receiver range once for all jobs using this tile.
shared uint selected[brick_words];
shared uint selected_pages;

void cull_sources(uint lane) {
    if (lane == 0u) selected_pages = 0u;
    barrier();
    if (lane >= uint(brick_words) || (tile_min >> 3) != (tile_max >> 3)) return;
    int table = TILE_WORDS * receiverTile(tile_min) + extended_list;
    uint page = 1u << lane;
    if ((lights[table] & page) == 0u) return;
    uint bricks = lights[table + 1 + int(lane)];
    uint visible = 0u;
    while (bricks != 0u) {
        int bit = findLSB(bricks);
        bricks &= bricks - 1u;
        ivec3 base = sourceBrick(tile_min & ~7, 32 * int(lane) + bit);
        vec3 gap = max(vec3(max(tile_min - base - 4, base - tile_max - 1)), vec3(0.0));
        if (dot(gap, gap) < LAMP_RADIUS * LAMP_RADIUS) visible |= 1u << bit;
    }
    selected[lane] = visible;
    if (visible != 0u) atomicOr(selected_pages, page);
}

vec3 project_sources(vec3 receiver, ivec3 owner, vec3 normal, LampFootprint footprint) {
    vec3 sum = vec3(0.0);
    ivec3 cell = ivec3(floor(receiver));
    int table = TILE_WORDS * receiverTile(cell) + extended_list;
    bool same_cluster = (tile_min >> 3) == (tile_max >> 3);
    uint pages = same_cluster ? selected_pages : lights[table];
    while (pages != 0u) {
        int page = findLSB(pages);
        pages &= pages - 1u;
        uint bricks = same_cluster ? selected[page] : lights[table + 1 + page];
        while (bricks != 0u) {
            int address = 32 * page + findLSB(bricks);
            bricks &= bricks - 1u;
            ivec3 brick = sourceBrick(cell & ~7, address);
            vec3 center = vec3(brick) + 2.0 - receiver;
            vec3 gap = max(abs(center) - 2.0, vec3(0.0));
            if (dot(gap, gap) >= LAMP_RADIUS * LAMP_RADIUS ||
                dot(center, normal) + 2.0 * dot(abs(normal), vec3(1.0)) <= 0.0) continue;
            uvec2 mask = extended_sources[brickIndex(brick)];
            while ((mask.x | mask.y) != 0u) {
                ivec3 target = worldTakePoint(mask, brick);
                if (target == owner || target == cell) continue;
                uint kind = kind_at(target);
                vec3 delta = lampCenter(target, kind) - receiver;
                float distance_squared = dot(delta, delta);
                float facing = dot(normal, delta);
                if (facing <= 0.0 || distance_squared >= LAMP_RADIUS * LAMP_RADIUS) continue;
                uint emitter = texelFetch(voxelScene, target, 0).r;
                float level = cellGlow(emitter);
                vec3 tint = emitter_tint(emitter);
                float share = extended_share(level, kind == KV_SOLID, tint);
                float traced = receiver_fraction(footprint, target, diffuse_support(level, kind, tint));
                float strength = (1.0 - traced) * share * lampIntensity(level, distance_squared, kind == KV_SOLID);
                if (strength <= 0.0) continue;
                vec3 visible = lamp_visibility(receiver, delta, target, kind, float(LAMP_SAMPLES));
                sum += visible * tint * (strength * facing * inversesqrt(distance_squared));
            }
        }
    }
    return sum;
}

// Work in 16x16 tiles. Sixteen interior samples and a one-sample
// apron give the same interpolation footprint on either side of a tile.
// Every uncovered receiver gets an independent job in the same queue.
const int tile_edge = 16;
const int sample_step = 4;
const int row_size = tile_edge / sample_step + 2;
const int coarse_count = row_size * row_size;
const int tile_area = tile_edge * tile_edge;
shared vec4 sample_plane[coarse_count];
shared vec4 job_position[coarse_count + tile_area];
shared vec2 job_normal[coarse_count + tile_area];
shared vec3 result[coarse_count + tile_area];
shared uint job_count;

vec4 read_receiver(ivec2 pixel, out vec2 encoded_normal) {
    encoded_normal = vec2(0.0);
    if (any(lessThan(pixel, ivec2(0))) || any(greaterThanEqual(pixel, ivec2(renderSize()))))
        return vec4(0.0);
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * pixelSize());
    if (!hit.found || voxel_support(hit.position, NEAR_LAMP_RADIUS) <= 0.0) return vec4(0.0);
    vec4 surface = texelFetch(colortex3, pixel, 0);
    encoded_normal = surface.xy;
    vec3 normal = octDecode(surface.xy);
    vec3 receiver = cellSpace(hit.position) + normal * 0.026;
    int tile = lightTile(receiver);
    if (lights[tile + extended_list] == 0u || isolated_share(tile, receiver) == 1.0) return vec4(0.0);
    int material = unpackSurfaceId(surface);
    bool emissive = unpack_surface_lighting(surface, material).emission > 0.0 && material != MAT_ENTITY;
    return vec4(hit.position, emissive ? 2.0 : 1.0);
}

float matched_weight(vec4 plane, vec3 position, vec3 normal) {
    if (plane.w == 0.0) return 0.0;
    vec3 face = octDecode(plane.yz);
    float separation = abs(dot(face, position) - plane.x);
    return float(dot(face, normal) > 0.999 && separation < 0.01);
}

vec3 evaluate_receiver(vec4 hit, vec2 encoded_normal) {
    if (hit.w == 0.0) return vec3(0.0);
    vec3 normal = octDecode(encoded_normal);
    vec3 position = cellSpace(hit.xyz);
    vec3 receiver = position + normal * 0.026;
    vec3 grid = position + normal * 0.499 - 0.5;
    LampFootprint footprint = LampFootprint(ivec3(floor(grid)), vec4(0.0), vec4(0.0));
    float support = 0.0;
    for (int corner = 0; corner < 8; ++corner) {
        ivec3 offset = (ivec3(corner) >> ivec3(0, 1, 2)) & 1;
        uint kind = kind_at(footprint.base + offset);
        if (kind == KV_SOLID || kind == KV_UNKNOWN) continue;
        vec3 axis = mix(1.0 - fract(grid), fract(grid), vec3(offset));
        float weight = axis.x * axis.y * axis.z;
        if (corner < 4) footprint.lower[corner] = weight;
        else footprint.upper[corner - 4] = weight;
        support += weight;
    }
    if (support > 0.0) {
        footprint.lower /= support;
        footprint.upper /= support;
    }
    ivec3 owner = hit.w > 1.0 ? ivec3(floor(position - normal * 0.025)) : ivec3(-1);
    return project_sources(receiver, owner, normal, footprint);
}

void main() {
    uint lane = gl_LocalInvocationIndex;
    ivec2 tile_base = ivec2(gl_WorkGroupID.xy) * tile_edge;
    if (lane == 0u) {
        job_count = uint(coarse_count);
        tile_min = extent;
        tile_max = ivec3(-1);
    }
    barrier();
    if (lane < uint(coarse_count)) {
        ivec2 location = ivec2(int(lane) % row_size, int(lane) / row_size);
        ivec2 pixel = tile_base + (location - 1) * sample_step + sample_step / 2;
        vec2 face;
        vec4 hit = read_receiver(pixel, face);
        include_receiver(hit, face);
        sample_plane[lane] = vec4(dot(octDecode(face), hit.xyz), face, hit.w);
        job_position[lane] = hit;
        job_normal[lane] = face;
    }
    barrier();
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    vec2 face;
    vec4 hit = read_receiver(pixel, face);
    vec2 local = vec2(ivec2(gl_LocalInvocationID.xy) - sample_step / 2) / float(sample_step) + 1.0;
    ivec2 lower = ivec2(floor(local));
    int first = lower.x + lower.y * row_size;
    ivec4 corners = first + ivec4(0, 1, row_size, row_size + 1);
    vec4 weights = vec4(0.0);
    uint own_job = 0u;
    if (hit.w > 0.0) {
        vec2 fraction = fract(local);
        weights = vec4(1.0 - fraction.x, fraction.x, 1.0 - fraction.x, fraction.x)
                  * vec4(1.0 - fraction.yy, fraction.yy);
        vec3 normal = octDecode(face);
        for (int index = 0; index < 4; ++index)
            weights[index] *= matched_weight(sample_plane[corners[index]], hit.xyz, normal);
        float support = dot(weights, vec4(1.0));
        if (support > 0.0) {
            weights /= support;
        } else {
            include_receiver(hit, face);
            own_job = atomicAdd(job_count, 1u);
            job_position[own_job] = hit;
            job_normal[own_job] = face;
        }
    }
    barrier();
    if (tile_max.x < 0) {
        if (all(lessThan(pixel, ivec2(renderSize())))) imageStore(colorimg18, pixel, vec4(0.0));
        return;
    }
    cull_sources(lane);
    barrier();
    for (uint job = lane; job < job_count; job += uint(tile_area))
        result[job] = evaluate_receiver(job_position[job], job_normal[job]);
    barrier();
    if (any(greaterThanEqual(pixel, ivec2(renderSize())))) return;
    vec3 irradiance = vec3(0.0);
    if (own_job > 0u) {
        irradiance = result[own_job];
    } else if (hit.w > 0.0) {
        for (int index = 0; index < 4; ++index)
            irradiance += weights[index] * result[corners[index]];
    }
    imageStore(colorimg18, pixel, vec4(irradiance, 1.0));
}
