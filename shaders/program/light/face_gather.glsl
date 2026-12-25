#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/light/surface_grid.glsl"
#include "/lib/environment/incident_sky.glsl"
#include "/lib/light/history.glsl"
#include "/program/light/incident.glsl"

// One workgroup integrates the exposed faces of a world block, including
// neighbouring faces along the view boundary.
shared vec3 partial_flux[32];

vec3 hemisphere_ray(int axis, int side, int index, int count, float rotation) {
    float radius_squared = (float(index) + 0.5) / float(count);
    float angle = 6.2831853 * fract(float(index) * 0.618033989 + rotation);
    vec3 direction;
    direction[axis] = (side == 0 ? 1.0 : -1.0) * sqrt(1.0 - radius_squared);
    direction[(axis + 1) % 3] = cos(angle) * sqrt(radius_squared);
    direction[(axis + 2) % 3] = sin(angle) * sqrt(radius_squared);
    return direction;
}

vec3 integrate_face(ivec3 owner, int axis, int side, float skylight) {
    vec3 normal = vec3(face_offset(axis, side));
    vec3 origin = vec3(owner) + 0.5 + 0.515 * normal - eyePoint();
    uint sequence = lamp_seed(ivec2(draftIndex(owner), 0), uint(axis * 2 + side));
    float rotation = lamp_random(sequence);
    int lane = int(gl_LocalInvocationIndex);
    int count = 64 * KV_DIFFUSE_SAMPLES;
    sequence += uint(lane) * 0x85ebca6bu;
    vec3 flux = vec3(0.0);
    for (int index = lane; index < count; index += 32) {
        vec3 ray = hemisphere_ray(axis, side, index, count, rotation);
        flux += world_incident(origin, ray, skylight, 1.0);
        flux += sample_remote_lamps(origin, normal, normal, sequence);
    }
    partial_flux[lane] = flux;
    barrier();
    for (int span = 16; span > 0; span >>= 1) {
        if (lane < span) partial_flux[lane] += partial_flux[lane + span];
        barrier();
    }
    vec3 result = partial_flux[0] / float(count);
    barrier();
    return result;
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
                    if (refresh || probeData[address][side] == 0u || brick_was_edited(adjacent)
                        || lamp_paths_edited(adjacent))
                        pending_faces |= 1u << axis;
                    continue;
                }
            }
            probeData[address] = uvec2(0u);
        }
    }
    barrier();
    for (int axis = 0; axis < 3; ++axis) {
        if ((pending_faces & (1u << axis)) == 0u) continue;
        int side = int(center[axis] > 0.0);
        vec3 flux = integrate_face(owner, axis, side, skyAccess(worldLoad(owner)));
        if (gl_LocalInvocationIndex == 0u) {
            uvec2 pair = uvec2(0);
            uint medium = kind_at(owner + face_offset(axis, side));
            pair[side] = packEnergy(flux) | (medium << 24u);
            probeData[face_address(owner, axis)] = pair;
        }
    }
}
