#include "/lib/light/daylight.glsl"
#include "/lib/light/lattice.glsl"
#include "/lib/water/medium.glsl"
bool refreshProbe(ivec3 cell) {
    ivec3 old = cell - ivec3(floor(eyePoint() - viewDeltaCells())) + gridSize / 2;
    int mask = KV_GI_INTERVAL - 1;
    int phase = (cell.y + ((cell.z + cellOrigin().z) >> 4)) & mask;
    return frameCounter <= 1 || !inGrid(old) || windowMoved() || phase == (frameCounter & mask)
           || changes[brickIndex(cell)] != 0u;
}

float probeSky(ivec3 cell) {
    if (is_end) return 1.0;
    if (is_nether) return 0.0;
    uvec2 self = worldLoad(cell);
    if (self.x != 0u) return skyAccess(self);
    float best = -1.0;
    const ivec3 dirs[6] =
        ivec3[6](ivec3(1, 0, 0), ivec3(-1, 0, 0), ivec3(0, 1, 0), ivec3(0, -1, 0), ivec3(0, 0, 1), ivec3(0, 0, -1));
    for (int direction_index = 0; direction_index < 6; direction_index++) {
        uvec2 neighbor_voxel = worldLoad(cell + dirs[direction_index]);
        if (neighbor_voxel.x != 0u) best = max(best, skyAccess(neighbor_voxel));
    }
    return best >= 0.0 ? best : float(eyeBrightnessSmooth.y) / 240.0;
}

// A continuous sky boundary plus diffuse transport from the first visible
// face. This is radiance sampled over solid angle, with no inverse-square
// attenuation on a ray. Sun and direct lamps remain separate terms.
vec3 gatherRay(ivec3 cell, vec3 ray_direction, vec3 sky, vec3 direct, vec3 lightDir, int sampleDir, float cellSky) {
    ivec3 ray_cell = cell;
    ivec3 offset = ivec3(sign(ray_direction));
    vec3 stride = 1.0 / max(abs(ray_direction), vec3(1e-5));
    vec3 next = 0.5 * stride;
    vec3 throughput = vec3(1.0);
    float wet = worldKind(worldLoad(cell)) == 3u ? min(next.x, min(next.y, next.z)) : 0.0;
    for (int step_index = 0; step_index < KV_GI_STEPS; step_index++) {
        float end = min(next.x, min(next.y, next.z));
        ivec3 axis = ivec3(lessThanEqual(next, vec3(end)));
        ivec3 stepDir = offset * axis;
        ray_cell += stepDir;
        next += vec3(axis) * stride;
        uvec2 voxel = worldLoad(ray_cell);
        uint kind = worldKind(voxel);
        if (kind == KV_UNKNOWN) {
            ray_cell -= stepDir;
            break;
        }
        if (kind == KV_AIR || kind == KV_THIN) continue;
        if (cellId(voxel.x) == MAT_LAVA) return throughput * molten(worldAlbedo(voxel));
        if (kind == KV_GLASS) {
            throughput *= glassTransmission(voxel);
            continue;
        }
        if (kind == KV_WATER) {
            wet += min(next.x, min(next.y, next.z)) - end;
            continue;
        }
        vec3 face_normal = -vec3(stepDir);
        if (kind == KV_PARTIAL) {
            float exitT = min(next.x, min(next.y, next.z));
            vec3 inv = mix(-stride, stride, greaterThanEqual(ray_direction, vec3(0.0)));
            if (!shapeHit(voxel, vec3(cell - ray_cell) + 0.5, inv, end, exitT, face_normal)) continue;
        }
        ivec3 adjacent = ray_cell - stepDir;
        uvec2 outside = worldLoad(adjacent);
        float open = skyAccess(voxel);
        // Only higher bounces cross a frame boundary. Reuse the previous
        // incident hemisphere at this exact world cell, never its camera image.
        int face = face_normal.x != 0.0 ? 0 : face_normal.y != 0.0 ? 1 : 2;
        int side = int(face_normal[face] < 0.0);
        vec3 ambient = sky * mix(open, open * open, 0.45) * (0.65 + 0.35 * face_normal.y);
        ivec3 old = adjacent - ivec3(floor(eyePoint() - viewDeltaCells())) + gridSize / 2;
        if (KV_GI_FEEDBACK > 0.0 && frameCounter > 1 && inGrid(old)) {
            vec3 previous = energy(filteredLobe(3 * gridIndex(old) + face)[side]);
            ambient = mix(ambient, previous,
                          KV_GI_FEEDBACK * probeCoverage(vec3(adjacent) + 0.5 - (eyePoint() - viewDeltaCells())));
        }
        vec3 flux = ambient + KV_LAMPS * lampIrradiance(adjacent, face_normal);
        bool submerged = worldKind(outside) == KV_WATER;
        float cosine = max(0.0, dot(face_normal, submerged ? refractedSun(lightDir) : lightDir));
        if (cosine > 0.0 && (open > 0.0 || submerged)) {
            ivec3 probe_cell = adjacent - gridBase();
            vec3 trans = inGrid(probe_cell) ? unpackUnorm4x8(directProbe(gridIndex(probe_cell)).x).rgb
                                            : vec3(smoothstep(0.68, 1.0, open));
            flux += direct * cosine * trans;
        }
        vec3 albedo = worldAlbedo(voxel);
        vec3 outgoing =
            min(vec3(0.83), albedo * albedo) * flux + KV_LAMPS * worldTint(voxel) * worldEmission(voxel) * 0.06;
        if (kind == 4u) outgoing += vec3(0.15, 0.28, 0.1) * sky * open;
        if (wet > 0.0) throughput *= exp(-waterAttenuation(viewerClimate()) * wet);
        return throughput * min(vec3(3.0), outgoing);
    }
    uvec2 tail = worldLoad(ray_cell);
    float open = tail.x != 0u ? skyAccess(tail) : cellSky;
// Opposite rays use opposite signs of the same cached sky gradient.
#ifdef KV_END
    vec3 horizon = sky + (sampleDir < 0 ? -1.0 : 1.0) * airLight(abs(sampleDir)) * KV_SKY;
#else
    vec3 horizon = ray_direction.y > 0.0 ? sky : sky * 0.23 + direct * min(0.16, lightDir.y * 0.16);
#endif
    if (wet > 0.0) throughput *= exp(-waterAttenuation(viewerClimate()) * wet);
    return throughput * horizon * mix(open, open * open, 0.45);
}

void main() {
    ivec3 probe_cell = gridInvocation();
    ivec3 cell = gridBase() + probe_cell;
    int base = draftBase + 3 * draftIndex(cell);
    if (!refreshProbe(cell)) return;
    uint type = worldKind(worldLoad(cell));
    if (type == 0u || type == 2u) {
        probeData[base] = probeData[base + 1] = probeData[base + 2] = uvec2(0);
        return;
    }
    vec3 sky = skyIrradiance();
    vec3 lightDir = keyDir();
    vec3 direct = atmosphericBeam();
    if (is_overworld && dot(sunDir(), lightDir) > 0.0) direct *= 1.25 * KV_SUN;
    // Equal-area rings, quarter-turn symmetries and antipodal pairs. The
    // integration has unit gain for a constant radiance field on every face.
    mat3 plus = mat3(0.0), minus = mat3(0.0);
    vec3 weight = vec3(0.0);
    // Complementary latitudes and azimuths at adjacent probes. Anchor to the
    // absolute block lattice so scrolling and camera jitter cannot move the pattern.
    ivec3 world = cell + cellOrigin().xyz;
    int layer = (world.x + 3 * world.y + 5 * world.z) & 7;
    float cellSky = probeSky(cell);
    for (int direction_index = 0; direction_index < probePairs(); direction_index++) {
        vec3 probe_direction = probeDirection(layer, direction_index);
        int shift = 8 + layer * probePairs() + direction_index;
        vec3 positive_radiance = gatherRay(cell, probe_direction, sky, direct, lightDir, shift, cellSky);
        vec3 negative_radiance = gatherRay(cell, -probe_direction, sky, direct, lightDir, -shift, cellSky);
        vec3 pos = max(vec3(0.0), probe_direction);
        vec3 neg = max(vec3(0.0), -probe_direction);
        plus += outerProduct(positive_radiance, pos) + outerProduct(negative_radiance, neg);
        minus += outerProduct(positive_radiance, neg) + outerProduct(negative_radiance, pos);
        weight += abs(probe_direction);
    }
    for (int direction_index = 0; direction_index < 3; direction_index++) {
        plus[direction_index] /= weight[direction_index];
        minus[direction_index] /= weight[direction_index];
    }
    for (int direction_index = 0; direction_index < 3; direction_index++)
        probeData[base + direction_index] =
            uvec2(packEnergy(plus[direction_index]), packEnergy(minus[direction_index]));
}
