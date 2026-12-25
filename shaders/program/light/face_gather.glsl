#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/light/surface_grid.glsl"
#include "/lib/environment/incident_sky.glsl"
#include "/lib/light/history.glsl"
#include "/program/light/incident.glsl"

// One workgroup integrates the exposed faces of a world block, including
// neighbouring faces along the view boundary.
// Nearby hits carry parallax. At longer ranges the angular footprint
// covers the face, so its four quarters can share one radiance estimate.
shared vec4 distant_flux[32];
shared vec4 local_flux[32];

vec3 hemisphere_ray(int axis, int side, int index, int count, float rotation) {
    float radius_squared = (float(index) + 0.5) / float(count);
    float angle = 6.2831853 * fract(float(index) * 0.618033989 + rotation);
    vec3 direction;
    direction[axis] = (side == 0 ? 1.0 : -1.0) * sqrt(1.0 - radius_squared);
    direction[(axis + 1) % 3] = cos(angle) * sqrt(radius_squared);
    direction[(axis + 2) % 3] = sin(angle) * sqrt(radius_squared);
    return direction;
}

// Each group of eight lanes integrates a quarter of the face. Stratify
// positions independently of angles so a crossed cutout cannot cover
// the whole hemisphere just because its sheets meet at the block centre.
void integrate_face(ivec3 owner, int axis, int side, float skylight) {
    ivec3 outward = face_offset(axis, side);
    vec3 center = vec3(owner) + 0.5 + 0.515 * vec3(outward) - eyePoint();
    int lane = int(gl_LocalInvocationIndex);
    int quadrant = lane / 8;
    int local_lane = lane % 8;
    vec2 quadrant_base = vec2(quadrant & 1, quadrant >> 1);
    int slot = draftIndex(owner);
    float rotation = hash12(vec2(slot % gridSize.x, (slot / gridSize.x) * 6 + axis * 2 + side));
    rotation += float(quadrant) * 0.25;
    const int ray_count = 16 * KV_DIFFUSE_SAMPLES;
    vec4 local_sum = vec4(0.0);
    vec4 distant_sum = vec4(0.0);
    for (int index = local_lane; index < ray_count; index += 8) {
        vec3 ray = hemisphere_ray(axis, side, index, ray_count, rotation);
        vec2 within_quadrant = fract((float(index) + 0.5) * vec2(0.754877666, 0.569840296));
        vec2 offset = (quadrant_base + within_quadrant) * 0.5 - 0.5;
        vec3 origin = center;
        origin[(axis + 1) % 3] += offset.x;
        origin[(axis + 2) % 3] += offset.y;
        float range_squared;
        vec3 incoming = world_incident(origin, ray, skylight, 1.0, range_squared);
        // One cosine-weighted direction covers roughly 1 / ray_count
        // of the projected hemisphere. Compare its footprint with the
        // half-block spacing. Keep the solid angle of each quarter local.
        const float spacing_squared = 0.5 * 0.5;
        float footprint_squared = range_squared / float(ray_count);
        float shared_weight = footprint_squared / (footprint_squared + spacing_squared);
        local_sum += vec4((1.0 - shared_weight) * incoming, shared_weight);
        distant_sum += shared_weight * vec4(incoming, 1.0);
    }
    local_flux[lane] = local_sum;
    distant_flux[lane] = distant_sum;
    barrier();
    for (int span = 4; span > 0; span >>= 1) {
        if (local_lane < span) {
            local_flux[lane] += local_flux[lane + span];
            distant_flux[lane] += distant_flux[lane + span];
        }
        barrier();
    }
    if (lane < 2) {
        vec4 distant = distant_flux[0] + distant_flux[8] + distant_flux[16] + distant_flux[24];
        vec3 mean_radiance = distant.rgb / max(distant.a, 1e-6);
        uint tag = transport_medium(kind_at(owner + outward)) | (uint(side) << 7u);
        uvec2 row;
        for (int column = 0; column < 2; ++column) {
            vec4 local = local_flux[(2 * lane + column) * 8];
            row[column] = packEnergy((local.rgb + local.a * mean_radiance) / float(ray_count));
        }
        probeData[face_address(owner, axis) + lane] = row | (tag << 24u);
    }
    barrier();
}

// Expand the frustum by the reconstruction footprint. A sample cannot
// leave the update set until the last visible neighbour stops reading it.
// Rows of clip space give the four plane equations even with a zoom lens.
bool in_gather_frustum(vec3 center) {
    mat4 transform = gbufferProjection * gbufferModelView;
    vec4 clip = transform * vec4(center, 1.0);
    mat4 planes = transpose(transform);
    // Half a block along the normal and at most 1.5 along each tangent.
    float radius = sqrt(0.5 * 0.5 + 2.0 * 1.5 * 1.5);
    for (int axis = 0; axis < 2; ++axis) {
        vec4 plane = planes[3] - sign(clip[axis]) * planes[axis];
        if (clip.w - abs(clip[axis]) < -radius * length(plane.xyz)) return false;
    }
    return true;
}

// Decide once per block. A workgroup may not diverge around the
// barriers that reduce the hemisphere, including on GPUs with 16 lanes.
shared uint pending_faces;

void main() {
    ivec3 owner = gridBase() + ivec3(gl_WorkGroupID);
    vec3 center = vec3(owner) + 0.5 - eyePoint();
    if (gl_LocalInvocationIndex == 0u) {
        pending_faces = 0u;
        bool visible = kind_at(owner) == KV_SOLID && in_gather_frustum(center);
        ivec3 previous_cell = owner - ivec3(floor(eyePoint() - camera_displacement())) + gridSize / 2;
        int slot = draftIndex(owner);
        int phase = slot ^ (slot >> 6);
        bool refresh = ((phase ^ frameCounter) & (KV_GI_INTERVAL - 1)) == 0
                       || frameCounter <= 1 || !inGrid(previous_cell) || brick_was_edited(owner)
                       || lamp_paths_edited(owner) || held_light_change(center) > 0.0;
        for (int axis = 0; axis < 3; ++axis) {
            int address = face_address(owner, axis);
            if (visible && abs(center[axis]) >= 0.5) {
                int side = int(center[axis] > 0.0);
                ivec3 adjacent = owner + face_offset(axis, side);
                uint kind = kind_at(adjacent);
                if (kind != KV_SOLID && kind != KV_UNKNOWN) {
                    if (refresh || face_tag(owner, axis, side) == 0u || brick_was_edited(adjacent)
                        || lamp_paths_edited(adjacent))
                        pending_faces |= 1u << axis;
                    continue;
                }
            }
            probeData[address] = uvec2(0u);
            probeData[address + 1] = uvec2(0u);
        }
    }
    barrier();
    for (int axis = 0; axis < 3; ++axis) {
        if ((pending_faces & (1u << axis)) == 0u) continue;
        int side = int(center[axis] > 0.0);
        integrate_face(owner, axis, side, skyAccess(worldLoad(owner)));
    }
}
