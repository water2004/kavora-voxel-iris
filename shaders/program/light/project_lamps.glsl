#include "/program/light/receivers.glsl"
#include "/lib/light/lamp_visibility.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);

vec3 project_sources(vec3 receiver, ivec3 owner, vec3 normal, LampFootprint footprint) {
    vec3 sum = vec3(0.0);
    ivec3 cell = ivec3(floor(receiver));
    int table = TILE_WORDS * receiverTile(cell) + extended_list;
    uint pages = lights[table];
    int page = 0;
    uint bricks = 0u;
    ivec3 brick = ivec3(0);
    uvec2 sources = uvec2(0u);

    // Drain each brick before fetching the next one. Keep the visibility
    // query outside the page and brick scans when the driver inlines it.
    for (;;) {
        if ((sources.x | sources.y) == 0u) {
            if (bricks == 0u) {
                if (pages == 0u) break;
                page = findLSB(pages);
                pages &= pages - 1u;
                bricks = lights[table + 1 + page];
                continue;
            }

            int address = 32 * page + findLSB(bricks);
            bricks &= bricks - 1u;
            brick = sourceBrick(cell & ~7, address);
            vec3 center = vec3(brick) + 2.0 - receiver;
            vec3 gap = max(abs(center) - 2.0, vec3(0.0));
            if (dot(gap, gap) >= LAMP_RADIUS * LAMP_RADIUS ||
                dot(center, normal) + 2.0 * dot(abs(normal), vec3(1.0)) <= 0.0) continue;
            sources = extended_sources[brickIndex(brick)];
            continue;
        }

        ivec3 target = worldTakePoint(sources, brick);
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
    return sum;
}

vec3 evaluate_receiver(vec4 hit, vec2 encoded_normal) {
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

// Groups consume contiguous spans, so dense geometry can use more
// than one group while entirely empty regions never enter the light loop.
void main() {
    uint group = gl_WorkGroupID.x + gl_WorkGroupID.y * gl_NumWorkGroups.x;
    uint job = group * (gl_WorkGroupSize.x * gl_WorkGroupSize.y) + gl_LocalInvocationIndex;
    if (job >= projection_count) return;
    uint index = projection_pixel[job];
    uint width = uint(renderSize().x);
    ivec2 pixel = ivec2(index % width, index / width);
    vec2 face;
    vec4 hit = read_receiver(pixel, face);
    imageStore(colorimg18, pixel, vec4(evaluate_receiver(hit, face), -1.0));
}
