#include "/lib/light/field.glsl"
// The outer diffuse cascade integrates stationary illumination only.
// Four parallel beams per cube face cover the complete 2x2 footprint.
// The input is always the direct field; never feed back last frame's bounce.
vec3 gatherLamp(ivec3 cell, ivec3 stepDir) {
    vec3 transmittance = vec3(1.0);
    vec3 ray_direction = vec3(stepDir);
    for (int step_index = 0; step_index < 8; step_index++) {
        cell += stepDir;
        uvec2 voxel = worldLoad(cell);
        uint kind = worldKind(voxel);
        if (kind == KV_UNKNOWN) break;
        if (kind == KV_AIR || kind == KV_THIN) continue;
        if (kind == KV_GLASS) {
            transmittance *= glassTransmission(voxel);
            continue;
        }
        if (kind == KV_WATER) {
            transmittance *= exp(-waterAttenuation(viewerClimate()));
            continue;
        }
        if (cellId(voxel.x) == MAT_LAVA) return molten(worldAlbedo(voxel)) * transmittance;
        vec3 face_normal = -ray_direction;
        if (kind == KV_PARTIAL) {
            vec3 inv = mix(vec3(1e20), ray_direction, notEqual(stepDir, ivec3(0)));
            if (!shapeHit(voxel, 0.5 - ray_direction, inv, 0.5, 1.5, face_normal)) continue;
        }
        vec3 albedo = worldAlbedo(voxel);
        vec3 light = cosineResponse(lampAt(cell - stepDir), face_normal);
        return transmittance * min(vec3(0.83), albedo * albedo) * light;
    }
    return vec3(0.0);
}

shared uint dirty, lit;
void main() {
    ivec3 tileBase = 8 * ivec3(gl_WorkGroupID.xzy);
    // A bounce ray spans at most one adjacent tile. Check the seven
    // possible dependencies once for the group, including source removal.
    uint sample_index = gl_LocalInvocationIndex;
    if (sample_index == 0u) {
        dirty = 0u;
        lit = 0u;
    }
    barrier();
    if (sample_index < 7u) {
        ivec3 cell = tileBase;
        if (sample_index != 0u) cell[(sample_index - 1u) >> 1u] += (sample_index & 1u) == 1u ? -8 : 8;
        if (worldContains(cell)) {
            int tile_index = receiverTile(cell);
            if (lampDirty[tile_index] != 0u) atomicOr(dirty, 1u);
            if (lights[tile_index * TILE_WORDS] != 0u) atomicOr(lit, 1u);
        }
    }
    barrier();
    if (dirty == 0u) return;
    ivec3 sub = ivec3(gl_LocalInvocationID.x, 0, gl_LocalInvocationID.y);
    ivec3 base = tileBase + 2 * ivec3(sub.x & 3, (sub.x >> 2) + (sub.z >> 2) * 2, sub.z & 3);
    uint open = 0u;
    for (int sample_index = 0; sample_index < 8; sample_index++) {
        uint kind = worldKind(worldLoad(base + cornerOffset(sample_index)));
        if (kind != KV_SOLID && kind != KV_UNKNOWN && kind != KV_GLASS) open |= 1u << sample_index;
    }
    vec3 total = vec3(0.0), first = vec3(0.0);
    if (open != 0u && lit != 0u) {
        for (int face = 0; face < 6; face++) {
            int axis = face >> 1;
            ivec3 dir = ivec3(0);
            dir[axis] = (face & 1) * 2 - 1;
            vec3 radiance = vec3(0.0);
            for (int face_corner = 0; face_corner < 4; face_corner++) {
                ivec3 corner_offset = ivec3(0);
                corner_offset[axis] = face & 1;
                corner_offset[(axis + 1) % 3] = face_corner & 1;
                corner_offset[(axis + 2) % 3] = face_corner >> 1;
                // If the face itself lies in a wall, start one step back.
                // Do not drop the wall's reflected light or sample its far side.
                if (!openCorner(open, corner_offset)) corner_offset -= dir;
                if (openCorner(open, corner_offset)) radiance += gatherLamp(base + corner_offset, dir);
            }
            total += radiance;
            first += vec3(dir) * luminance(radiance);
        }
    }
    uvec2 result = packDirect(vec3(0.0), total / 24.0, first / 24.0);
    result.x |= open;
    lampData[bounceIndex(base)] = result;
}
