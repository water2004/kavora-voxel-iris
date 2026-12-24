#include "/lib/light/field.glsl"
// A group owns one world-aligned 8³ receiver tile. A 14 m lamp can
// overlap four 4³ bricks beyond either side of the tile. Compact those
// bricks, not individual lamps: even an entirely emissive tile fits.
const int halo = int(ceil(LAMP_RADIUS / 4.0));
const int span = 2 + 2 * halo;
const int candidates = span * span * span;
const int cells_per_lane = (candidates + 63) / 64;
shared uint offsets[64];
shared uint occupied[candidates];
shared uint count;
shared uint dirty;

ivec3 sourceBrick(ivec3 base, int brick_index) {
    return base + 4 * (ivec3(brick_index % span, brick_index / (span * span), (brick_index / span) % span) - halo);
}

void collect(ivec3 base, uint lane) {
    uint bits = 0u;
    for (int lane_offset = 0; lane_offset < cells_per_lane; lane_offset++) {
        int brick_index = int(lane) * cells_per_lane + lane_offset;
        if (brick_index >= candidates) break;
        ivec3 brick_position = sourceBrick(base, brick_index);
        if (!worldContains(brick_position)) continue;
        uvec2 mask = worldPointMask(brick_position);
        if ((mask.x | mask.y) != 0u) bits |= 1u << lane_offset;
    }
    offsets[lane] = bitCount(bits);
    barrier();
    // Deterministic scan. The per-pixel visibility byte and its source
    // order must agree on every replay, including after a window scroll.
    if (lane == 0u) {
        uint sum = 0u;
        for (int brick_index = 0; brick_index < 64; brick_index++) {
            uint write_offset = offsets[brick_index];
            offsets[brick_index] = sum;
            sum += write_offset;
        }
        count = sum;
    }
    barrier();
    uint write_index = offsets[lane];
    while (bits != 0u) {
        occupied[write_index++] = lane * cells_per_lane + findLSB(bits);
        bits &= bits - 1u;
    }
    barrier();
}

// Sparse tiles index each emitter for the visibility masks. On overflow,
// retain the complete 4^3 brick neighbourhood around this 8^3 receiver.
// The one-brick apron covers the support of nearLampWeight.
void detailList(ivec3 base, int tile) {
    uint light_count = 0u;
    uvec2 nearby = uvec2(0);
    for (int brick_index = 0; brick_index < int(count); brick_index++) {
        ivec3 brick = sourceBrick(base, int(occupied[brick_index]));
        ivec3 brick_offset = (brick - base + 4) / 4;
        if (all(lessThan(uvec3(brick_offset), uvec3(4)))) {
            int bit = brick_offset.x + 4 * brick_offset.z + 16 * brick_offset.y;
            nearby[bit >> 5] |= 1u << (bit & 31);
        }
        if (light_count > DETAIL_LIMIT) continue;
        uvec2 mask = worldPointMask(brick);
        while ((mask.x | mask.y) != 0u && light_count <= DETAIL_LIMIT) {
            ivec3 cell = worldTakePoint(mask, brick);
            float level = cellGlow(texelFetch(voxelScene, cell, 0).r);
            vec3 distance_to_tile = max(abs(lampCenter(cell - base, kind_at(cell)) - 4.0) - 4.0, vec3(0.0));
            if (lampIntensity(level, dot(distance_to_tile, distance_to_tile)) <= 0.0) continue;
            if (light_count < DETAIL_LIMIT) lights[tile + 2 + light_count] = uint(world_slot_index(cell));
            light_count++;
        }
    }
    if (light_count > DETAIL_LIMIT) {
        lights[tile + 2] = nearby.x;
        lights[tile + 3] = nearby.y;
    }
    lights[tile] = light_count;
}

uvec2 directAt(ivec3 cell, ivec3 base, out uvec2 distant) {
    distant = uvec2(0);
    if (count == 0u) return uvec2(0);
    uint receiver_kind = kind_at(cell);
    if (receiver_kind == KV_UNKNOWN || receiver_kind == KV_SOLID) return uvec2(0);
    vec3 receiver_position = vec3(cell) + 0.5;
    vec3 total = vec3(0.0), first_moment = vec3(0.0);
    vec3 distant_energy = vec3(0.0), distant_moment = vec3(0.0);
    vec3 unshadowed = vec3(0.0);
    for (int brick_index = 0; brick_index < int(count); brick_index++) {
        ivec3 brick = sourceBrick(base, int(occupied[brick_index]));
        vec3 near = max(abs(vec3(brick) + 2.0 - receiver_position) - 2.0, vec3(0.0));
        if (dot(near, near) >= LAMP_RADIUS * LAMP_RADIUS) continue;
        uvec2 mask = worldPointMask(brick);
        while ((mask.x | mask.y) != 0u) {
            ivec3 target = worldTakePoint(mask, brick);
            uint emitter = texelFetch(voxelScene, target, 0).r;
            uint kind = kind_at(target);
            vec3 delta = lampCenter(target, kind) - receiver_position;
            float distance_squared = dot(delta, delta);
            float strength = lampIntensity(cellGlow(emitter), distance_squared, kind == KV_SOLID);
            if (strength <= 0.0) continue;
            vec3 light_direction = delta * inversesqrt(max(1e-6, distance_squared));
            vec3 incoming = emitter_tint(emitter) * (0.25 * strength);
            float nearWeight = nearLampWeight(distance_squared);
            unshadowed += incoming * nearWeight;
            if (target != cell) {
                incoming *= lampSegment(receiver_position, delta, target);
            }
            // A probe within its own emitter has no preferred direction.
            // Its isotropic energy belongs to the volume, never the surface.
            vec3 moment = target == cell ? vec3(0.0) : light_direction * luminance(incoming);
            float farWeight = 1.0 - nearWeight;
            total += incoming;
            first_moment += moment;
            distant_energy += incoming * farWeight;
            distant_moment += moment * farWeight;
        }
    }
    // The otherwise unused RGB slot carries the incident-weighted local
    // transmission for secondary hits without a per-emitter visibility bit.
    vec3 visibility = (total - distant_energy) / max(vec3(1e-7), unshadowed);
    distant = packDirect(visibility, distant_energy, distant_moment);
    return packDirect(vec3(0.0), total, first_moment);
}

// The cache wraps in world coordinates. Scrolling changes the available
// source halo only at the entering and leaving sides of the window.
bool halo_changed(ivec3 base) {
    ivec3 old_base = base + cellOrigin() - cell_origin_at(previousCameraPositionInt);
    const ivec3 margin = ivec3(4 * halo);
    return min(base, margin) != min(old_base, margin)
           || min(extent - base - 8, margin) != min(extent - old_base - 8, margin);
}

void main() {
    ivec3 base = 8 * ivec3(gl_WorkGroupID.xzy);
    int tile = receiverTile(base);
    uint lane = gl_LocalInvocationIndex;
    if (lane == 0u) dirty = frameCounter <= 1 || halo_changed(base) ? brick_light_changed : 0u;
    barrier();
    uint changes = 0u;
    for (int brick_index = int(lane); brick_index < candidates; brick_index += 64) {
        ivec3 brick_position = sourceBrick(base, brick_index);
        if (worldContains(brick_position)) changes |= brick_flags[brickIndex(brick_position)];
    }
    // Biome weights can decay for many seconds after the RGB extinction
    // has settled. Only the extinction enters a lamp's water segments.
    if ((changes & brick_has_water) != 0u
        && waterAttenuation(viewerClimate()) != waterAttenuation(previous_lamp_climate)
        && lights[TILE_WORDS * tile] != 0u)
        changes |= brick_light_changed;
    changes &= brick_light_changed | brick_edited;
    if (changes != 0u) atomicOr(dirty, changes);
    barrier();
    if ((dirty & brick_light_changed) == 0u) {
        if (lane == 0u) lampDirty[tile] = dirty;
        return;
    }
    collect(base, lane);
    if (lane == 0u) detailList(base, TILE_WORDS * tile);
    bool changed = false;
    for (int cell_y = 0; cell_y < 8; cell_y++) {
        ivec3 cell = base + ivec3(gl_LocalInvocationID.x, cell_y, gl_LocalInvocationID.y);
        int slot = world_slot_index(cell);
        uvec2 distant;
        uvec2 direct = directAt(cell, base, distant);
        changed = changed || direct != lampData[slot] || distant != lampData[distantBase + slot];
        lampData[slot] = direct;
        lampData[distantBase + slot] = distant;
    }
    if (changed) atomicOr(dirty, lamp_field_changed);
    barrier();
    if (lane == 0u) lampDirty[tile] = dirty;
}
