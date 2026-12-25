#include "/lib/light/daylight.glsl"
#include "/lib/light/lattice.glsl"
#include "/lib/light/history.glsl"
#include "/lib/water/medium.glsl"
bool refreshProbe(ivec3 cell) {
    ivec3 previous_probe = cell - ivec3(floor(eyePoint() - camera_displacement())) + gridSize / 2;
    int mask = KV_GI_INTERVAL - 1;
    int phase = (cell.y + ((cell.z + cellOrigin().z) >> 4)) & mask;
    return frameCounter <= 1 || !inGrid(previous_probe) || windowMoved() || phase == (frameCounter & mask)
           || brick_was_edited(cell) || lamp_field_updated(cell)
           || held_light_change(vec3(cell) + 0.5 - eyePoint()) >= 1.0;
}

float probeSky(ivec3 cell, uvec2 origin_voxel) {
    if (is_end) return 1.0;
    if (is_nether) return 0.0;
    if (origin_voxel.x != 0u) return skyAccess(origin_voxel);
    float best = -1.0;
    const ivec3 dirs[6] =
        ivec3[6](ivec3(1, 0, 0), ivec3(-1, 0, 0), ivec3(0, 1, 0), ivec3(0, -1, 0), ivec3(0, 0, 1), ivec3(0, 0, -1));
    for (int direction_index = 0; direction_index < 6; direction_index++) {
        uvec2 neighbor_voxel = worldLoad(cell + dirs[direction_index]);
        if (neighbor_voxel.x != 0u) best = max(best, skyAccess(neighbor_voxel));
    }
    return best >= 0.0 ? best : float(eyeBrightnessSmooth.y) / 240.0;
}

struct ProbeOrigin {
    ivec3 cell;
    uvec2 voxel;
    uint kind;
    float sky_access;
};

struct ProbeIllumination {
    vec3 sky;
    vec3 direct;
    vec3 light_direction;
};

vec3 probe_hit_radiance(ivec3 adjacent, uvec2 voxel, uint kind, vec3 face_normal, bool submerged,
                        ProbeIllumination illumination) {
    float sky_access = skyAccess(voxel);
    // Only higher bounces cross a frame boundary. Reuse the previous
    // incident hemisphere at this exact world cell, never its camera image.
    int face = face_normal.x != 0.0 ? 0 : face_normal.y != 0.0 ? 1 : 2;
    int side = int(face_normal[face] < 0.0);
    vec3 ambient =
        illumination.sky * mix(sky_access, sky_access * sky_access, 0.45) * (0.65 + 0.35 * face_normal.y);
    vec3 previous_eye = eyePoint() - camera_displacement();
    ivec3 previous_probe = adjacent - ivec3(floor(previous_eye)) + gridSize / 2;
    if (KV_GI_FEEDBACK > 0.0 && inGrid(previous_probe)) {
        // Edits already replace the direct term below. Discarding the previous
        // bounce for an entire workgroup would stamp its bounds onto the room.
        bool reset = frameCounter <= 1
                     || held_light_change(vec3(adjacent) + 0.5 - eyePoint()) >= 1.0;
        float feedback = KV_GI_FEEDBACK * probeCoverage(vec3(adjacent) + 0.5 - previous_eye);
        if (reset) {
            // The outer field integrates the current stationary lamps. It
            // preserves their bounce when a handheld source disappears,
            // without importing the old source or dropping all room light.
            ambient += feedback * KV_LAMPS * outerIrradiance(adjacent, 2.0 * face_normal);
        } else {
            vec3 previous = energy(filteredLobe(3 * gridIndex(previous_probe) + face)[side]);
            ambient = mix(ambient, previous, feedback);
        }
    }
    vec3 flux = ambient + KV_LAMPS * lampIrradiance(adjacent, face_normal);
    float cosine = max(0.0, dot(face_normal, submerged ? refractedSun(illumination.light_direction)
                                                       : illumination.light_direction));
    if (cosine > 0.0 && (sky_access > 0.0 || submerged)) {
        ivec3 probe_cell = adjacent - gridBase();
        vec3 sun_transmission = inGrid(probe_cell) ? unpackUnorm4x8(directProbe(gridIndex(probe_cell)).x).rgb
                                                   : vec3(smoothstep(0.68, 1.0, sky_access));
        flux += illumination.direct * cosine * sun_transmission;
    }
    vec3 albedo = worldAlbedo(voxel);
    vec3 outgoing =
        min(vec3(0.83), albedo * albedo) * flux + KV_LAMPS * emitter_tint(voxel.x) * worldEmission(voxel) * 0.06;
    if (kind == KV_LEAVES && !submerged) outgoing += albedo * albedo * foliage_skylight(face_normal, sky_access);
    return min(vec3(3.0), outgoing);
}

// A continuous sky boundary plus diffuse transport from the first visible
// face. This is radiance sampled over solid angle, with no inverse-square
// attenuation on a ray. Sun and direct lamps remain separate terms.
vec3 gather_probe_ray(ProbeOrigin origin, vec3 ray_direction, ProbeIllumination illumination, int sky_lobe) {
    ivec3 ray_cell = origin.cell;
    ivec3 offset = ivec3(sign(ray_direction));
    vec3 stride = 1.0 / max(abs(ray_direction), vec3(1e-5));
    vec3 boundary_distances = 0.5 * stride;
    vec3 throughput = vec3(1.0);
    uvec2 last_voxel = origin.voxel;
    uint last_kind = origin.kind;
    float water_distance =
        last_kind == KV_WATER ? min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z)) : 0.0;
    for (int step_index = 0; step_index < KV_GI_STEPS; step_index++) {
        float entry_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
        ivec3 axis = ivec3(lessThanEqual(boundary_distances, vec3(entry_distance)));
        ivec3 cell_step = offset * axis;
        ray_cell += cell_step;
        boundary_distances += vec3(axis) * stride;
        uvec2 voxel = worldLoad(ray_cell);
        uint kind = worldKind(voxel);
        if (kind == KV_UNKNOWN) break;
        bool submerged = last_kind == KV_WATER;
        last_kind = kind;
        last_voxel = voxel;
        if (kind == KV_AIR || kind == KV_THIN) continue;
        if (cellId(voxel.x) == MAT_LAVA) return throughput * molten(worldAlbedo(voxel));
        if (kind == KV_GLASS) {
            throughput *= glassTransmission(voxel);
            continue;
        }
        if (kind == KV_WATER) {
            water_distance +=
                min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z)) - entry_distance;
            continue;
        }
        vec3 face_normal = -vec3(cell_step);
        if (kind == KV_PARTIAL) {
            float exit_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
            vec3 inverse_direction = mix(-stride, stride, greaterThanEqual(ray_direction, vec3(0.0)));
            if (!shapeHit(ray_cell, voxel, vec3(origin.cell - ray_cell) + 0.5, inverse_direction, entry_distance,
                          exit_distance, face_normal))
                continue;
        }
        vec3 outgoing = probe_hit_radiance(ray_cell - cell_step, voxel, kind, face_normal, submerged, illumination);
        if (water_distance > 0.0) throughput *= exp(-waterAttenuation(viewerClimate()) * water_distance);
        return throughput * outgoing;
    }
    float sky_access = last_voxel.x != 0u ? skyAccess(last_voxel) : origin.sky_access;
// Opposite rays use opposite signs of the same cached sky gradient.
#ifdef KV_END
    vec3 horizon = illumination.sky + (sky_lobe < 0 ? -1.0 : 1.0) * airLight(abs(sky_lobe)) * KV_SKY;
#else
    vec3 horizon =
        ray_direction.y > 0.0
            ? illumination.sky
            : illumination.sky * 0.23 + illumination.direct * min(0.16, illumination.light_direction.y * 0.16);
#endif
    if (water_distance > 0.0) throughput *= exp(-waterAttenuation(viewerClimate()) * water_distance);
    return throughput * horizon * mix(sky_access, sky_access * sky_access, 0.45);
}

void main() {
    ivec3 probe_cell = probe_coordinates(gl_GlobalInvocationID.xy);
    ivec3 cell = gridBase() + probe_cell;
    int draft_lobe = draftBase + 3 * draftIndex(cell);
    if (!refreshProbe(cell)) return;
    uvec2 origin_voxel = worldLoad(cell);
    uint origin_kind = worldKind(origin_voxel);
    if (origin_kind == KV_UNKNOWN || origin_kind == KV_SOLID) {
        probeData[draft_lobe] = probeData[draft_lobe + 1] = probeData[draft_lobe + 2] = uvec2(0);
        return;
    }
    vec3 sky = skyIrradiance();
    vec3 light_direction = keyDir();
    vec3 direct = keyLight();
    // Equal-area rings, quarter-turn symmetries and antipodal pairs. The
    // integration has unit gain for a constant radiance field on every face.
    mat3 positive_face_irradiance = mat3(0.0), negative_face_irradiance = mat3(0.0);
    vec3 axis_weights = vec3(0.0);
    // Complementary latitudes and azimuths at adjacent probes. Anchor to the
    // absolute block lattice so scrolling and camera jitter cannot move the pattern.
    ivec3 world_cell = cell + cellOrigin().xyz;
    int layer = (world_cell.x + 3 * world_cell.y + 5 * world_cell.z) & 7;
    ProbeOrigin origin = ProbeOrigin(cell, origin_voxel, origin_kind, probeSky(cell, origin_voxel));
    ProbeIllumination illumination = ProbeIllumination(sky, direct, light_direction);
    for (int direction_index = 0; direction_index < probePairs(); direction_index++) {
        vec3 probe_direction = probeDirection(layer, direction_index);
        int lobe_index = 8 + layer * probePairs() + direction_index;
        vec3 positive_radiance = gather_probe_ray(origin, probe_direction, illumination, lobe_index);
        vec3 negative_radiance = gather_probe_ray(origin, -probe_direction, illumination, -lobe_index);
        vec3 positive_axis_weights = max(vec3(0.0), probe_direction);
        vec3 negative_axis_weights = max(vec3(0.0), -probe_direction);
        positive_face_irradiance += outerProduct(positive_radiance, positive_axis_weights)
                                    + outerProduct(negative_radiance, negative_axis_weights);
        negative_face_irradiance += outerProduct(positive_radiance, negative_axis_weights)
                                    + outerProduct(negative_radiance, positive_axis_weights);
        axis_weights += abs(probe_direction);
    }
    for (int axis = 0; axis < 3; axis++) {
        vec3 positive = positive_face_irradiance[axis] / axis_weights[axis];
        vec3 negative = negative_face_irradiance[axis] / axis_weights[axis];
        probeData[draft_lobe + axis] = uvec2(packEnergy(positive), packEnergy(negative));
    }
}
