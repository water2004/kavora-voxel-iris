layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups = ivec3(8, 320, 1);

#include "/lib/light/field.glsl"
#include "/lib/world/scene.glsl"
#include "/lib/light/daylight.glsl"
#include "/lib/light/lattice.glsl"
#include "/lib/light/history.glsl"
#include "/lib/water/medium.glsl"
bool probe_needs_refresh(ivec3 cell) {
    ivec3 previous_probe = cell - ivec3(floor(eye_in_grid() - camera_displacement())) + probe_extent / 2;
    int mask = KV_GI_INTERVAL - 1;
    int phase = (cell.y + ((cell.z + voxel_origin().z) >> 4)) & mask;
    return frameCounter <= 1 || !in_probe_grid(previous_probe) || voxel_window_moved() || phase == (frameCounter & mask)
           || brick_was_edited(cell) || lamp_field_updated(cell)
           || held_light_change(vec3(cell) + 0.5 - eye_in_grid()) >= 1.0;
}

float probe_sky_access(ivec3 cell, uvec2 origin_voxel) {
    if (is_end) return 1.0;
    if (is_nether) return 0.0;
    if (origin_voxel.x != 0u) return voxel_sky_access(origin_voxel);
    float best = -1.0;
    for (int direction_index = 0; direction_index < 6; direction_index++) {
        uvec2 neighbor_voxel = load_voxel(cell + face_step(direction_index ^ 1));
        if (neighbor_voxel.x != 0u) best = max(best, voxel_sky_access(neighbor_voxel));
    }
    return best >= 0.0 ? best : eye_sky_access();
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
    float sky_access = voxel_sky_access(voxel);
    // Only higher bounces cross a frame boundary. Reuse the previous
    // incident hemisphere at this exact world cell, never its camera image.
    int normal_axis = face_normal.x != 0.0 ? 0 : face_normal.y != 0.0 ? 1 : 2;
    int lobe_side = int(face_normal[normal_axis] < 0.0);
    vec3 ambient =
        illumination.sky * mix(sky_access, sky_access * sky_access, 0.45) * (0.65 + 0.35 * face_normal.y);
    vec3 previous_eye = eye_in_grid() - camera_displacement();
    ivec3 previous_probe = adjacent - ivec3(floor(previous_eye)) + probe_extent / 2;
    if (KV_GI_FEEDBACK > 0.0 && in_probe_grid(previous_probe)) {
        // Edits already replace the direct term below. Discarding the previous
        // bounce for an entire workgroup would stamp its bounds onto the room.
        bool reset = frameCounter <= 1
                     || held_light_change(vec3(adjacent) + 0.5 - eye_in_grid()) >= 1.0;
        float feedback = KV_GI_FEEDBACK * probe_window_weight(vec3(adjacent) + 0.5 - previous_eye);
        if (reset) {
            // The outer field integrates the current stationary lamps. It
            // preserves their bounce when a handheld source disappears,
            // without importing the old source or dropping all room light.
            ambient += feedback * KV_LAMPS * outer_bounce_irradiance(adjacent, 2.0 * face_normal);
        } else {
            int pair_index = 3 * probe_grid_index(previous_probe) + normal_axis;
            vec3 previous = unpack_radiance(filtered_lobe_pair(pair_index)[lobe_side]);
            ambient = mix(ambient, previous, feedback);
        }
    }
    vec3 flux = ambient + KV_LAMPS * full_lamp_irradiance(adjacent, face_normal);
    float cosine = max(0.0, dot(face_normal, submerged ? refracted_sun_direction(illumination.light_direction)
                                                       : illumination.light_direction));
    if (cosine > 0.0) {
        ivec3 probe_cell = adjacent - probe_grid_origin();
        vec3 sun_transmission = in_probe_grid(probe_cell)
                                    ? sun_transmission_at(probe_grid_index(probe_cell))
                                    : vec3(smoothstep(0.68, 1.0, sky_access));
        flux += illumination.direct * cosine * sun_transmission;
    }
    vec3 sprite_color = cell_color(voxel.x);
    vec3 linear_albedo = sprite_color * sprite_color;
    vec3 reflected = min(vec3(0.83), linear_albedo) * flux;
    vec3 lamp_tint = emitter_tint(cell_material(voxel.x), sprite_color);
    vec3 outgoing = reflected + KV_LAMPS * lamp_tint * cell_light_fraction(voxel.x) * 0.06;
    if (kind == KV_LEAVES && !submerged) outgoing += linear_albedo * foliage_skylight(face_normal, sky_access);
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
    vec3 water_optical_depth = vec3(0.0);
    if (last_kind == KV_WATER) {
        float distance_to_edge = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
        water_optical_depth = voxel_water_extinction(last_voxel.x) * distance_to_edge;
    }
    for (int step_index = 0; step_index < KV_GI_STEPS; step_index++) {
        float entry_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
        ivec3 axis = ivec3(lessThanEqual(boundary_distances, vec3(entry_distance)));
        ivec3 cell_step = offset * axis;
        ray_cell += cell_step;
        boundary_distances += vec3(axis) * stride;
        uvec2 voxel = load_voxel(ray_cell);
        uint kind = voxel_kind(voxel);
        if (kind == KV_UNKNOWN) break;
        bool submerged = last_kind == KV_WATER;
        last_kind = kind;
        last_voxel = voxel;
        if (kind == KV_AIR || kind == KV_THIN) continue;
        if (cell_material(voxel.x) == MAT_LAVA)
            return throughput * exp(-water_optical_depth) * molten(cell_color(voxel.x));
        if (kind == KV_GLASS || kind == KV_WATER) {
            float exit_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
            float path = exit_distance - entry_distance;
            if (kind == KV_GLASS) throughput *= glass_transmission(voxel.x, path);
            else water_optical_depth += voxel_water_extinction(voxel.x) * path;
            continue;
        }
        vec3 face_normal = -vec3(cell_step);
        if (kind == KV_PARTIAL) {
            float exit_distance = min(boundary_distances.x, min(boundary_distances.y, boundary_distances.z));
            vec3 inverse_direction = mix(-stride, stride, greaterThanEqual(ray_direction, vec3(0.0)));
            vec3 local_origin = vec3(origin.cell - ray_cell) + 0.5;
            if (!voxel_shape_hit(ray_cell, voxel, local_origin, inverse_direction, entry_distance, exit_distance,
                                 face_normal))
                continue;
        }
        vec3 outgoing = probe_hit_radiance(ray_cell - cell_step, voxel, kind, face_normal, submerged, illumination);
        if (water_optical_depth.x > 0.0) throughput *= exp(-water_optical_depth);
        return throughput * outgoing;
    }
    float sky_access = last_voxel.x != 0u ? voxel_sky_access(last_voxel) : origin.sky_access;
// Opposite rays use opposite signs of the same cached sky gradient.
#ifdef KV_END
    vec3 horizon = illumination.sky + (sky_lobe < 0 ? -1.0 : 1.0) * sky_probe(abs(sky_lobe)) * KV_SKY;
#else
    vec3 horizon =
        ray_direction.y > 0.0
            ? illumination.sky
            : illumination.sky * 0.23 + illumination.direct * min(0.16, illumination.light_direction.y * 0.16);
#endif
    if (water_optical_depth.x > 0.0) throughput *= exp(-water_optical_depth);
    return throughput * horizon * mix(sky_access, sky_access * sky_access, 0.45);
}

void main() {
    ivec3 probe_cell = probe_coordinates(gl_GlobalInvocationID.xy);
    ivec3 cell = probe_grid_origin() + probe_cell;
    int draft_lobe = draft_lobe_base + 3 * draft_probe_index(cell);
    if (!probe_needs_refresh(cell)) return;
    uvec2 origin_voxel = load_voxel(cell);
    uint origin_kind = voxel_kind(origin_voxel);
    if (origin_kind == KV_UNKNOWN || origin_kind == KV_SOLID) {
        probe_data[draft_lobe] = probe_data[draft_lobe + 1] = probe_data[draft_lobe + 2] = uvec2(0);
        return;
    }
    vec3 sky = diffuse_sky_light();
    vec3 light_direction = key_light_direction();
    vec3 direct = surface_beam();
    // Equal-area rings, quarter-turn symmetries and antipodal pairs. The
    // integration has unit gain for a constant radiance field on every face.
    IrradianceCube irradiance = IrradianceCube(mat3(0.0), mat3(0.0));
    vec3 axis_weights = vec3(0.0);
    // Complementary latitudes and azimuths at adjacent probes. Anchor to the
    // absolute block lattice so scrolling and camera jitter cannot move the pattern.
    ivec3 world_cell = cell + voxel_origin().xyz;
    int orientation = probe_orientation(world_cell);
    ProbeOrigin origin = ProbeOrigin(cell, origin_voxel, origin_kind, probe_sky_access(cell, origin_voxel));
    ProbeIllumination illumination = ProbeIllumination(sky, direct, light_direction);
    for (int direction_index = 0; direction_index < probe_pair_count; direction_index++) {
        vec3 probe_direction = probe_pair_direction(orientation, direction_index);
        int lobe_index = sky_gradient_base + orientation * probe_pair_count + direction_index;
        vec3 positive_radiance = gather_probe_ray(origin, probe_direction, illumination, lobe_index);
        vec3 negative_radiance = gather_probe_ray(origin, -probe_direction, illumination, -lobe_index);
        add_direction(irradiance, positive_radiance, probe_direction);
        add_direction(irradiance, negative_radiance, -probe_direction);
        axis_weights += abs(probe_direction);
    }
    for (int axis = 0; axis < 3; axis++) {
        vec3 positive = irradiance.positive[axis] / axis_weights[axis];
        vec3 negative = irradiance.negative[axis] / axis_weights[axis];
        probe_data[draft_lobe + axis] = uvec2(pack_radiance(positive), pack_radiance(negative));
    }
}
