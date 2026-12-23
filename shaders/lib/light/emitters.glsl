#include "/lib/light/screen_trace.glsl"
uniform sampler2D shadowRanks;

// Blue-noise sample offsets advance independently of the 8-phase camera.
// Unsigned wraparound keeps precision independent of session length.
vec2 shadowShift(ivec2 p, bool temporal) {
    vec2 rank = texelFetch(shadowRanks, p%textureSize(shadowRanks, 0), 0).rg;
    vec2 shift = (rank*255.0+0.5)/256.0;
    uvec2 stepper = uint(frameCounter)*uvec2(0xc13fa9a9u, 0x91e10da5u);
    return temporal ? fract(shift+vec2(stepper>>8)*(1.0/16777216.0)) : shift;
}
// One bit per position on the light. Keep the sample set identical across
// packet traversal, transmissive materials and ray queries.
const int LAMP_SAMPLES = 13;
struct LampBeam {
    vec3 origin;
    vec3 delta;
    float radius;
    vec3 phase;
    int samples;
    float budget;
};

vec3 lampRay(LampBeam beam, int i) {
    // Traverse the original (1,3,5) lattice in steps of three modulo 13.
    // Prefixes span all axes and adding a tap never moves its predecessors.
    vec3 u = fract(beam.phase+float(i)*(vec3(3.0, 9.0, 2.0)/float(LAMP_SAMPLES)));
    return beam.delta+beam.radius*(2.0*u-1.0);
}

float lampWeight(LampBeam beam, int i) { return min(1.0, beam.budget-float(i)); }

// Fade only the outer part of each light before crossing a crowded tile.
// Close emitters keep the same receiver-space evaluation at every density.
float crowdCoverage(int tile, vec3 p, int budget) {
    uint mask = lights[tile+1];
    if (mask == 0u) return 0.0;
    if (lights[tile]>uint(budget)) return 1.0;
    vec3 local = fract(p*0.125)*8.0-4.0;
    float weight = 0.0;
    while (mask != 0u) {
        int i = findLSB(mask);
        mask &= mask-1u;
        vec3 delta = vec3(i%3, (i/9)%3, (i/3)%3)-1.0;
        vec3 v = max(abs(local-8.0*delta)-4.0, vec3(0.0));
        float dist2 = dot(v, v);
        if (dist2 >= 25.0) continue;
        int other = lightTile(p+8.0*delta);
        float density = smoothstep(0.5*float(budget), float(budget+1), float(lights[other]));
        weight = max(weight, density*(1.0-smoothstep(0.0, 25.0, dist2)));
    }
    return weight;
}

// Rays to the four corners of a square emitter. A full cube projects to
// at least the light's width in both transverse axes. Its projected bounds
// therefore clip a rectangle anchored at one or more of those corners.
vec2 projectedOccluder(vec3 p, vec3 delta, vec3 box, int axis, vec2 corner, float radius) {
    int x = (axis+1)%3, y = (axis+2)%3;
    vec3 a = box-p;
    vec3 b = a+1.0;
    float front = max(0.0001, min(a[axis]/delta[axis], b[axis]/delta[axis]));
    float back = max(front, max(a[axis]/delta[axis], b[axis]/delta[axis]));
    vec2 hi = mix(-vec2(a[x], a[y]), vec2(b[x], b[y]), lessThan(corner, vec2(0.0)));
    vec2 edge = max(hi/front, hi/back)+corner*vec2(delta[x], delta[y]);
    return clamp(0.5+0.5*edge/radius, 0.0, 1.0);
}

// Exact area of the complement of four corner rectangles. Sweep along U
// between the sorted rectangle edges and subtract the union along V.
float apertureArea(vec4 widths, vec4 heights) {
    vec4 u = vec4(widths.xy, 1.0-widths.zw);
    vec4 b = vec4(min(u.xy, u.zw), max(u.xy, u.zw));
    vec4 c = vec4(min(b.xz, b.yw), max(b.xz, b.yw));
    vec4 cuts = vec4(c.x, min(c.y, c.z), max(c.y, c.z), c.w);
    float area = 0.0, x0 = 0.0;
    for (int i = 0; i <= 4; i++) {
        float x1 = i<4 ? cuts[i] : 1.0;
        float mid = 0.5*(x0+x1);
        vec4 h = heights*vec4(lessThan(vec4(mid, mid, 1.0-mid, 1.0-mid), widths));
        area += max(0.0, 1.0-max(h.x, h.z)-max(h.y, h.w))*(x1-x0);
        x0 = x1;
    }
    return area;
}

// A fully classified hull has no cutouts, water or partial geometry.
// Find the first whole occluder without carrying general hit state.
bool cubeRay(vec3 p, vec3 d, ivec3 target, out vec3 box) {
    ivec3 cell = ivec3(floor(p));
    ivec3 s = 2*ivec3(greaterThanEqual(d, vec3(0.0)))-1;
    vec3 inv = vec3(s)/max(abs(d), vec3(1e-20));
    ivec3 edge = max(s, ivec3(0));
    // A 14 m light radius plus subcell offsets crosses at most 26 planes.
    for (int i = 0; i<27; i++) {
        if (cell == target) break;
        if (worldKind(worldLoad(cell)) == 2u) {
            box = vec3(cell);
            return true;
        }
        precise vec3 t = (vec3(cell+edge)-p)*inv;
        float m = min(t.x, min(t.y, t.z));
        cell += ivec3(lessThanEqual(t, vec3(m)))*s;
    }
    return false;
}

// The corner-rectangle proof applies only to solid cubes. Sample the
// interior of the source for arbitrary silhouettes, including gaps entirely
// surrounded by opaque edges. Shift the lattice with the same blue noise
// as the solar disk, so the sample boundaries cannot project as stripes.
vec3 apertureLight(vec3 p, vec3 delta, ivec3 cell, float radius, bool dry, float contribution) {
#ifdef KV_TEMPORAL_SAMPLING
    const bool temporal = true;
#else
    const bool temporal = false;
#endif
    vec2 shift = shadowShift(ivec2(gl_FragCoord.xy), temporal);
    // Spend the full budget on strong local lights, highlights, and frames
    // without temporal integration. Never use the first few hits to decide.
    float budget = float(LAMP_SAMPLES);
    if (temporal && frameCounter>1)
        budget = mix(5.0, budget, smoothstep(0.0, 1.0, contribution));
    LampBeam beam = LampBeam(p, delta, radius, vec3(shift, fract(shift.x+shift.y)), int(ceil(budget)), budget);
    vec3 sum = vec3(0.0);
    for (int i = 0; i<beam.samples; i++)
        sum += lampWeight(beam, i)*lampSegment(beam.origin, lampRay(beam, i), cell);
    return sum/budget;
}

vec3 lampVisibility(vec3 p, vec3 delta, vec3 d, ivec3 cell, uint type, bool cubes, bool dry, float contribution) {
    float radius = emitterRadius(type);
    if (!cubes) return apertureLight(p, delta, cell, radius, dry, contribution);
    vec3 ad = abs(d);
    int axis = ad.x>max(ad.y, ad.z) ? 0 : ad.y>ad.z ? 1 : 2;
    vec4 width = vec4(0.0), height = vec4(0.0);
    for (int j = 0; j<4; j++) {
        vec2 corner = 2.0*vec2(j>>1, j&1)-1.0;
        vec3 dir = delta;
        dir[(axis+1)%3] += radius*corner.x;
        dir[(axis+2)%3] += radius*corner.y;
        dir = normalize(dir);
        vec3 box;
        if (cubeRay(p, dir, cell, box)) {
            vec2 size = projectedOccluder(p, delta, box, axis, corner, radius);
            width[j] = size.x;
            height[j] = size.y;
        }
    }
    return vec3(apertureArea(width, height));
}

// The sparse list and dense brick mask describe the same world lights.
// Walk the latter lazily so a dense group never truncates the source set.
struct LampCursor {
    int index;
    uvec2 bricks;
    ivec3 brick;
    uvec2 points;
};

bool nextLamp(inout LampCursor cursor, int tile, int count, vec3 p, out ivec3 cell, out uint bit) {
    if (count <= DETAIL_LIMIT) {
        if (cursor.index == count) return false;
        bit = 1u<<cursor.index;
        cell = emitterCell(tile, cursor.index++);
        return true;
    }
    bit = 0u;
    while ((cursor.points.x|cursor.points.y) == 0u) {
        if ((cursor.bricks.x|cursor.bricks.y) == 0u) return false;
        ivec3 base = ivec3(floor(p))&~7;
        cursor.brick = base+4*(worldOffset4(worldTakeBit(cursor.bricks))-1);
        vec3 v = max(abs(vec3(cursor.brick)+2.0-p)-2.0, vec3(0.0));
        if (dot(v, v) >= NEAR_LAMP_RADIUS*NEAR_LAMP_RADIUS) continue;
        cursor.points = worldPointMask(cursor.brick);
    }
    cell = worldTakePoint(cursor.points, cursor.brick);
    return true;
}

vec3 localRadiance(vec3 p, ivec3 owner, vec3 n, vec3 distant, Highlight h, vec3 diffuse, float background, bool secondary, out vec3 specular) {
    specular = vec3(0.0);
    int tile = lightTile(p);
    int count = int(lights[tile]);
    if (count == 0) return distant;
    ivec3 receiver = ivec3(floor(p));
    bool dense = count>DETAIL_LIMIT;
    float detail = secondary || dense ? 0.0 : 1.0-crowdCoverage(tile, p, DETAIL_LIMIT);
    vec3 sum = distant*(1.0-detail);
    LampCursor cursor = LampCursor(0, uvec2(0), ivec3(0), uvec2(0));
    if (dense) cursor.bricks = uvec2(lights[tile+2], lights[tile+3]);
    uvec2 status = uvec2(0u);
    uvec2 shapeMasks = uvec2(0u);
    ivec3 q = receiver-gridBase();
    if (!dense && inGrid(q)) {
        int b = 3*gridIndex(q);
        status = filteredLobe(b)>>24;
        shapeMasks = filteredLobe(b+1)>>24;
    }
    for (; ; ) {
        ivec3 cell;
        uint bit;
        if (!nextLamp(cursor, tile, count, p, cell, bit)) break;
        if ((status.y&bit) != 0u || cell == owner) continue;
        uvec2 emitter = worldLoad(cell);
        vec3 delta = lampCenter(cell, worldKind(emitter))-p;
        float r2 = dot(delta, delta);
        float weight = mix(nearLampWeight(r2), 1.0, detail);
        float intensity = weight*lampIntensity(worldEmission(emitter), r2, worldKind(emitter) == KV_SOLID);
        if (intensity <= 0.0) continue;
        vec3 d = delta*inversesqrt(max(0.0001, r2));
        float factor = dot(n, d);
        if (factor <= 0.001) continue;
        vec3 highlight = vec3(0.0);
        if (h.alpha2>0.0) {
            float size = emitterRadius(worldKind(emitter));
            float radius2 = size*size/(r2+size*size);
            highlight = max(0.0, dot(h.normal, d))*ggx(h, d, radius2);
        }
        vec3 source = worldTint(emitter)*intensity;
        vec3 trans = vec3(1.0);
        if ((status.x&bit) == 0u && cell != receiver) {
            if (secondary) {
                trans = unpackUnorm4x8(distantLight(lampIndex(receiver)).x).rgb;
            } else {
                // Estimate the shadow's contrast before tracing. A bright
                // specular response can dominate even on a dark conductor.
                vec3 lit = (factor*diffuse+highlight)*source*KV_LAMPS;
                float peak = max(lit.x, max(lit.y, lit.z));
                float contribution = peak/(peak+background);
                trans = lampVisibility(p, delta, d, cell, worldKind(emitter), (shapeMasks.x&bit) != 0u, (shapeMasks.y&bit) != 0u, contribution);
            }
        }
        if (!secondary && cell != receiver && r2<100.0 && peak(trans)>0.01) {
            uint kind = worldKind(emitter);
            float halfExtent = kind == KV_SOLID ? 0.5 : max(emitterRadius(kind), 0.2);
            float halfSpan = halfExtent/max(abs(d.x), max(abs(d.y), abs(d.z)));
            trans *= screenContactShadow(p-eyePoint(), n, d, min(sqrt(r2)-halfSpan-0.08, 1.25));
        }
        source *= trans;
        sum += source*factor;
        specular += source*highlight;
    }
    return sum;
}
