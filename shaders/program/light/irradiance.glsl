#include "/lib/light/daylight.glsl"
#include "/lib/light/lattice.glsl"
#include "/lib/water/medium.glsl"
bool refreshProbe(ivec3 cell) {
    ivec3 old = cell-ivec3(floor(eyePoint()-viewDeltaCells()))+gridSize/2;
    int mask = KV_GI_INTERVAL-1;
    int phase = (cell.y+((cell.z+cellOrigin().z)>>4))&mask;
    return frameCounter <= 1 || !inGrid(old) || windowMoved() || phase == (frameCounter&mask)
        || changes[brickIndex(cell)] != 0u;
}
float probeSky(ivec3 cell) {
#ifdef KV_END
    return 1.0;
#elif defined(KV_NETHER)
    return 0.0;
#else
    uvec2 self = worldLoad(cell);
    if (self.x != 0u) return skyAccess(self);
    float best = -1.0;
    const ivec3 dirs[6] = ivec3[6](
        ivec3(1, 0, 0), ivec3(-1, 0, 0), ivec3(0, 1, 0),
        ivec3(0, -1, 0), ivec3(0, 0, 1), ivec3(0, 0, -1)
    );
    for (int i = 0; i < 6; i++) {
        uvec2 nb = worldLoad(cell + dirs[i]);
        if (nb.x != 0u) best = max(best, skyAccess(nb));
    }
    return best >= 0.0 ? best : float(eyeBrightnessSmooth.y) / 240.0;
#endif
}
// A continuous sky boundary plus diffuse transport from the first visible
// face. This is radiance sampled over solid angle, with no inverse-square
// attenuation on a ray. Sun and direct lamps remain separate terms.
vec3 gatherRay(ivec3 cell, vec3 d, vec3 sky, vec3 direct, vec3 lightDir, int sampleDir, float cellSky) {
    ivec3 p = cell;
    ivec3 offset = ivec3(sign(d));
    vec3 stride = 1.0/max(abs(d), vec3(1e-5));
    vec3 next = 0.5*stride;
    vec3 throughput = vec3(1.0);
    float wet = worldKind(worldLoad(cell)) == 3u ? min(next.x, min(next.y, next.z)) : 0.0;
    for (int i = 0; i<KV_GI_STEPS; i++) {
        float end = min(next.x, min(next.y, next.z));
        ivec3 axis = ivec3(lessThanEqual(next, vec3(end)));
        ivec3 stepDir = offset*axis;
        p += stepDir;
        next += vec3(axis)*stride;
        uvec2 v = worldLoad(p);
        uint k = worldKind(v);
        if (k == KV_UNKNOWN) { p -= stepDir; break; }
        if (k == KV_AIR || k == KV_THIN) continue;
        if (cellId(v.x) == MAT_LAVA) return throughput * molten(worldAlbedo(v));
        if (k == KV_GLASS) { throughput *= glassTransmission(v); continue; }
        if (k == KV_WATER) { wet += min(next.x, min(next.y, next.z))-end; continue; }
        vec3 n = -vec3(stepDir);
        if (k == KV_PARTIAL) {
            float exitT = min(next.x, min(next.y, next.z));
            vec3 inv = mix(-stride, stride, greaterThanEqual(d, vec3(0.0)));
            if (!shapeHit(v, vec3(cell-p)+0.5, inv, end, exitT, n)) continue;
        }
        ivec3 adjacent = p-stepDir;
        uvec2 outside = worldLoad(adjacent);
        float open = skyAccess(v);
        // Only higher bounces cross a frame boundary. Reuse the previous
        // incident hemisphere at this exact world cell, never its camera image.
        int face = n.x != 0.0 ? 0 : n.y != 0.0 ? 1 : 2;
        int side = int(n[face]<0.0);
        vec3 ambient = sky*mix(open, open*open, 0.45)*(0.65+0.35*n.y);
        ivec3 old = adjacent-ivec3(floor(eyePoint()-viewDeltaCells()))+gridSize/2;
        if (KV_GI_FEEDBACK>0.0 && frameCounter>1 && inGrid(old)) {
            vec3 previous = energy(filteredLobe(3*gridIndex(old)+face)[side]);
            ambient = mix(ambient, previous, KV_GI_FEEDBACK*probeCoverage(vec3(adjacent)+0.5-(eyePoint()-viewDeltaCells())));
        }
        vec3 flux = ambient+KV_LAMPS*lampIrradiance(adjacent, n);
        bool submerged = worldKind(outside) == KV_WATER;
        float cosine = max(0.0, dot(n, submerged ? refractedSun(lightDir) : lightDir));
        if (cosine>0.0 && (open>0.0 || submerged)) {
            ivec3 q = adjacent-gridBase();
            vec3 trans = inGrid(q) ? unpackUnorm4x8(directProbe(gridIndex(q)).x).rgb :
                vec3(smoothstep(0.68, 1.0, open));
            flux += direct*cosine*trans;
        }
        vec3 albedo = worldAlbedo(v);
        vec3 outgoing = min(vec3(0.83), albedo*albedo)*flux + KV_LAMPS*worldTint(v)*worldEmission(v)*0.06;
        if (k == 4u) outgoing += vec3(0.15, 0.28, 0.1)*sky*open;
        if (wet>0.0) throughput *= exp(-waterAttenuation(viewerClimate())*wet);
        return throughput*min(vec3(3.0), outgoing);
    }
    uvec2 tail = worldLoad(p);
    float open = tail.x != 0u ? skyAccess(tail) : cellSky;
    // Opposite rays use opposite signs of the same cached sky gradient.
    #ifdef KV_END
    vec3 horizon = sky+(sampleDir<0 ? -1.0 : 1.0)*airLight(abs(sampleDir))*KV_SKY;
#else
    vec3 horizon = d.y>0.0 ? sky : sky*0.23+direct*min(0.16, lightDir.y*0.16);
#endif
    if (wet>0.0) throughput *= exp(-waterAttenuation(viewerClimate())*wet);
    return throughput*horizon*mix(open, open*open, 0.45);
}

void main() {
    ivec3 q = gridInvocation();
    ivec3 cell = gridBase()+q;
    int base = draftBase+3*draftIndex(cell);
    if (!refreshProbe(cell)) return;
    uint type = worldKind(worldLoad(cell));
    if (type == 0u || type == 2u) {
        probeData[base] = probeData[base+1] = probeData[base+2] = uvec2(0);
        return;
    }
    vec3 sky = skyIrradiance();
    vec3 lightDir = keyDir();
    vec3 direct = atmosphericBeam();
#ifdef KV_OVERWORLD
    if (dot(sunDir(), lightDir)>0.0) direct *= 1.25*KV_SUN;
#endif
    // Equal-area rings, quarter-turn symmetries and antipodal pairs. The
    // integration has unit gain for a constant radiance field on every face.
    mat3 plus = mat3(0.0), minus = mat3(0.0);
    vec3 weight = vec3(0.0);
    // Complementary latitudes and azimuths at adjacent probes. Anchor to the
    // absolute block lattice so scrolling and camera jitter cannot move the pattern.
    ivec3 world = cell+cellOrigin().xyz;
    int layer = (world.x + 3*world.y + 5*world.z)&7;
    float cellSky = probeSky(cell);
    for (int i = 0; i<probePairs(); i++) {
        vec3 d = probeDirection(layer, i);
        int shift = 8+layer*probePairs()+i;
        vec3 a = gatherRay(cell, d, sky, direct, lightDir, shift, cellSky);
        vec3 b = gatherRay(cell, -d, sky, direct, lightDir, -shift, cellSky);
        vec3 pos = max(vec3(0.0), d);
        vec3 neg = max(vec3(0.0), -d);
        plus += outerProduct(a, pos)+outerProduct(b, neg);
        minus += outerProduct(a, neg)+outerProduct(b, pos);
        weight += abs(d);
    }
    for (int i = 0; i<3; i++) {
        plus[i] /= weight[i];
        minus[i] /= weight[i];
    }
    for (int i = 0; i<3; i++) probeData[base+i] = uvec2(packEnergy(plus[i]), packEnergy(minus[i]));
}
