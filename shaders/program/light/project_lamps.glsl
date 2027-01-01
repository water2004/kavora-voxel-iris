#include "/program/light/receivers.glsl"
#include "/lib/light/lamp_footprint.glsl"
#include "/lib/light/lamp_visibility.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);

vec3 project_sources(LampReceiver receiver, vec3 normal, LampFootprint footprint, out vec3 moment) {
    moment = vec3(0.0);
    vec3 irradiance = vec3(0.0);
    ivec3 cell = receiver.cell;
    int tile = receiver.tile;
    uint remaining_pages = lamp_tiles[tile].projected_pages;
    int page = 0;
    uint remaining_bricks = 0u;
    ivec3 brick_origin = ivec3(0);
    uvec2 remaining_sources = uvec2(0u);
    ivec3 emitter_cell;
    BlockLamp lamp;
    DiffuseSupport support;
    float projected_share;
    lamp.parts = 0u;

    // Drain each brick before fetching the next one. Keep the visibility
    // query outside the page and brick scans when the driver inlines it.
    for (;;) {
        while (lamp.parts == 0u && (remaining_sources.x | remaining_sources.y) == 0u) {
            if (remaining_bricks == 0u) {
                if (remaining_pages == 0u) return irradiance;
                page = findLSB(remaining_pages);
                remaining_pages &= remaining_pages - 1u;
                remaining_bricks = lamp_tiles[tile].projected_bricks[page];
                if (remaining_bricks == 0u) continue;
            }

            int address = 32 * page + findLSB(remaining_bricks);
            remaining_bricks &= remaining_bricks - 1u;
            brick_origin = source_brick_origin(receiver_tile_origin(cell), address);
            vec3 center = vec3(brick_origin) + 2.0 - receiver.position;
            vec3 gap = max(abs(center) - 2.0, vec3(0.0));
            if (dot(gap, gap) >= LAMP_RADIUS * LAMP_RADIUS ||
                dot(center, normal) + 2.0 * dot(abs(normal), vec3(1.0)) <= 0.0) continue;
            remaining_sources = extended_sources[local_brick_index(brick_origin)];
        }

        if (lamp.parts == 0u) {
            emitter_cell = take_lamp_cell(remaining_sources, brick_origin);
            if (emitter_cell == cell || (receiver.owner.present && emitter_cell == receiver.owner.cell)) continue;
            PreparedLamp record = prepared_lamp(emitter_cell);
            lamp = record.source;
            support = record.support;
            projected_share = record.extended;
        }
        LampGeometry shape = take_lamp_part(lamp);
        vec3 delta = vec3(emitter_cell) + shape.center - receiver.position;
        float distance_squared = dot(delta, delta);
        float facing = dot(normal, delta);
        if (facing <= 0.0 || distance_squared >= LAMP_RADIUS * LAMP_RADIUS) continue;
        float near_share = near_diffuse_share(footprint, emitter_cell, support);
        float strength = (1.0 - near_share) * projected_share
                         * lamp_intensity(lamp.normalized_level, distance_squared, shape.radius);
        if (strength <= 0.0) continue;
        vec3 visible = lamp_visibility(receiver.position, delta, emitter_cell, shape, float(LAMP_SAMPLES));
        float inverse_distance = inversesqrt(distance_squared);
        vec3 contribution = visible * lamp.tint * (strength * facing * inverse_distance);
        irradiance += contribution;
        float rim_cosine = sqrt(distance_squared / (distance_squared + shape.radius * shape.radius));
        moment += delta * (inverse_distance * luminance(contribution) * (0.5 + 0.5 * rim_cosine));
    }
}

vec3 evaluate_receiver(ProjectionReceiver hit, out vec3 moment) {
    vec3 normal = hit.normal;
    vec3 position = camera_to_grid(hit.camera_relative);
    vec3 grid = surface_probe_grid(position, normal);
    LampFootprint footprint = LampFootprint(ivec3(floor(grid)), vec4(0.0), vec4(0.0));
    float valid_weight = 0.0;
    uint reachable = 0u;
    for (int steps = 0; steps < 8; ++steps) {
        ivec3 cell;
        valid_weight += add_probe_corner(footprint, fract(grid), steps, reachable, cell);
    }
    normalize_footprint(footprint, valid_weight);
    LampOwner owner = emitter_owner(position, normal, hit.emitter_class);
    LampReceiver receiver = locate_lamp_receiver(position, normal, owner);
    return project_sources(receiver, normal, footprint, moment);
}

// Groups consume contiguous spans, so dense geometry can use more
// than one group while entirely empty regions never enter the light loop.
void main() {
    uint group = gl_WorkGroupID.x + gl_WorkGroupID.y * gl_NumWorkGroups.x;
    uint job = group * (gl_WorkGroupSize.x * gl_WorkGroupSize.y) + gl_LocalInvocationIndex;
    if (job >= projection_count) return;
    uint index = projection_pixel[job];
    uint width = uint(render_extent().x);
    ivec2 pixel = ivec2(index % width, index / width);
    // The queue contains only eligible opaque pixels. These consecutive
    // compute passes have no intervening depth, tile or surface updates.
    SceneHit hit = opaque_hit((vec2(pixel) + 0.5) * render_pixel_uv());
    ProjectionReceiver receiver = projection_receiver(hit.position, texelFetch(colortex3, pixel, 0));
    vec3 moment;
    vec3 irradiance = evaluate_receiver(receiver, moment);
    store_projection(pixel, irradiance, moment);
}
