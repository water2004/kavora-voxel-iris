#include "/lib/light/field.glsl"
// A group owns one world-aligned 8³ receiver tile. A 14 m lamp can
// overlap four 4³ bricks beyond either side of the tile. Compact those
// bricks, not individual lamps: even an entirely emissive tile fits.
const int halo = int(ceil(LAMP_RADIUS/4.0));
const int span = 2+2*halo;
const int candidates = span*span*span;
const int perLane = (candidates+63)/64;
shared uint offsets[64];
shared uint occupied[candidates];
shared uint count;
shared uint dirty;

ivec3 sourceBrick(ivec3 base, int i) {
    return base+4*(ivec3(i%span, i/(span*span), (i/span)%span)-halo);
}

void collect(ivec3 base, uint lane) {
    uint bits = 0u;
    for (int j = 0; j<perLane; j++) {
        int i = int(lane)*perLane+j;
        if (i >= candidates) break;
        ivec3 p = sourceBrick(base, i);
        if (!worldContains(p)) continue;
        uvec2 mask = worldPointMask(p);
        if ((mask.x|mask.y) != 0u) bits |= 1u<<j;
    }
    offsets[lane] = bitCount(bits);
    barrier();
    // Deterministic scan. The per-pixel visibility byte and its source
    // order must agree on every replay, including after a window scroll.
    if (lane == 0u) {
        uint sum = 0u;
        for (int i = 0; i<64; i++) {
            uint n = offsets[i];
            offsets[i] = sum;
            sum += n;
        }
        count = sum;
    }
    barrier();
    uint dst = offsets[lane];
    while (bits != 0u) {
        occupied[dst++] = lane*perLane+findLSB(bits);
        bits &= bits-1u;
    }
    barrier();
}

// Sparse tiles index each emitter for the visibility masks. On overflow,
// retain the complete 4^3 brick neighbourhood around this 8^3 receiver.
// The one-brick apron covers the support of nearLampWeight.
void detailList(ivec3 base, int tile) {
    uint n = 0u;
    uvec2 nearby = uvec2(0);
    for (int b = 0; b<int(count); b++) {
        ivec3 brick = sourceBrick(base, int(occupied[b]));
        ivec3 q = (brick-base+4)/4;
        if (all(lessThan(uvec3(q), uvec3(4)))) {
            int bit = q.x+4*q.z+16*q.y;
            nearby[bit>>5] |= 1u<<(bit&31);
        }
        if (n>DETAIL_LIMIT) continue;
        uvec2 mask = worldPointMask(brick);
        while ((mask.x|mask.y) != 0u && n <= DETAIL_LIMIT) {
            ivec3 cell = worldTakePoint(mask, brick);
            uvec2 v = worldLoad(cell);
            vec3 d = max(abs(lampCenter(cell-base, worldKind(v))-4.0)-4.0, vec3(0.0));
            if (lampIntensity(worldEmission(v), dot(d, d)) <= 0.0) continue;
            if (n<DETAIL_LIMIT) lights[tile+2+n] = uint(lampIndex(cell));
            n++;
        }
    }
    if (n>DETAIL_LIMIT) {
        lights[tile+2] = nearby.x;
        lights[tile+3] = nearby.y;
    }
    lights[tile] = n;
}

uvec2 directAt(ivec3 cell, ivec3 base, out uvec2 distant) {
    distant = uvec2(0);
    if (count == 0u) return uvec2(0);
    uint k = worldKind(worldLoad(cell));
    if (k == 0u || k == 2u) return uvec2(0);
    vec3 p = vec3(cell)+0.5;
    vec3 total = vec3(0.0), first = vec3(0.0);
    vec3 farEnergy = vec3(0.0), farMoment = vec3(0.0);
    vec3 unshadowed = vec3(0.0);
    for (int b = 0; b<int(count); b++) {
        ivec3 brick = sourceBrick(base, int(occupied[b]));
        vec3 near = max(abs(vec3(brick)+2.0-p)-2.0, vec3(0.0));
        if (dot(near, near) >= LAMP_RADIUS*LAMP_RADIUS) continue;
        uvec2 mask = worldPointMask(brick);
        while ((mask.x|mask.y) != 0u) {
            ivec3 target = worldTakePoint(mask, brick);
            uvec2 v = worldLoad(target);
            vec3 delta = lampCenter(target, worldKind(v))-p;
            float r2 = dot(delta, delta);
            float strength = lampIntensity(worldEmission(v), r2, worldKind(v) == KV_SOLID);
            if (strength <= 0.0) continue;
            vec3 d = delta*inversesqrt(max(1e-6, r2));
            vec3 incoming = worldTint(v)*(0.25*strength);
            float nearWeight = nearLampWeight(r2);
            unshadowed += incoming*nearWeight;
            if (target != cell) {
                incoming *= lampSegment(p, delta, target);
            }
            // A probe within its own emitter has no preferred direction.
            // Its isotropic energy belongs to the volume, never the surface.
            vec3 moment = target == cell ? vec3(0.0) : d*luminance(incoming);
            float farWeight = 1.0-nearWeight;
            total += incoming;
            first += moment;
            farEnergy += incoming*farWeight;
            farMoment += moment*farWeight;
        }
    }
    // The otherwise unused RGB slot carries the incident-weighted local
    // transmission for secondary hits without a per-emitter visibility bit.
    vec3 visibility = (total-farEnergy)/max(vec3(1e-7), unshadowed);
    distant = packDirect(visibility, farEnergy, farMoment);
    return packDirect(vec3(0.0), total, first);
}

void main() {
    ivec3 base = 8*ivec3(gl_WorkGroupID.xzy);
    int tile = receiverTile(base);
    uint lane = gl_LocalInvocationIndex;
    // The shadow stream has no section revisions. Compare the two
    // optical words per cell and invalidate the entire source halo.
    if (lane == 0u) dirty = uint(frameCounter <= 1 || windowMoved());
    barrier();
    for (int i = int(lane); i<candidates; i += 64) {
        ivec3 p = sourceBrick(base, i);
        if (worldContains(p) && changes[brickIndex(p)] != 0u) atomicOr(dirty, 1u);
    }
    barrier();
    if (lane == 0u) lampDirty[tile] = dirty;
    if (dirty == 0u) return;
    collect(base, lane);
    if (lane == 0u) detailList(base, TILE_WORDS*tile);
    for (int y = 0; y<8; y++) {
        ivec3 cell = base+ivec3(gl_LocalInvocationID.x, y, gl_LocalInvocationID.y);
        int slot = lampIndex(cell);
        uvec2 distant;
        lampData[slot] = directAt(cell, base, distant);
        lampData[distantBase+slot] = distant;
    }
}
