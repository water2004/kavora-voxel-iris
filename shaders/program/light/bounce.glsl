#include "/lib/light/field.glsl"
// The outer diffuse cascade integrates stationary illumination only.
// Four parallel beams per cube face cover the complete 2x2 footprint.
// The input is always the direct field; never feed back last frame's bounce.
vec3 gatherLamp(ivec3 p, ivec3 stepDir) {
    vec3 tr = vec3(1.0);
    vec3 d = vec3(stepDir);
    for (int i = 0; i<8; i++) {
        p += stepDir;
        uvec2 v = worldLoad(p);
        uint k = worldKind(v);
        if (k == KV_UNKNOWN) break;
        if (k == KV_AIR || k == KV_THIN) continue;
        if (k == KV_GLASS) { tr *= glassTransmission(v); continue; }
        if (k == KV_WATER) { tr *= exp(-waterAttenuation(viewerClimate())); continue; }
        if (cellId(v.x) == MAT_LAVA) return molten(worldAlbedo(v)) * tr;
        vec3 n = -d;
        if (k == KV_PARTIAL) {
            vec3 inv = mix(vec3(1e20), d, notEqual(stepDir, ivec3(0)));
            if (!shapeHit(v, 0.5-d, inv, 0.5, 1.5, n)) continue;
        }
        vec3 albedo = worldAlbedo(v);
        vec3 light = cosineResponse(lampAt(p-stepDir), n);
        return tr*min(vec3(0.83), albedo*albedo)*light;
    }
    return vec3(0.0);
}

shared uint dirty, lit;
void main() {
    ivec3 tileBase = 8*ivec3(gl_WorkGroupID.xzy);
    // A bounce ray spans at most one adjacent tile. Check the seven
    // possible dependencies once for the group, including source removal.
    uint i = gl_LocalInvocationIndex;
    if (i == 0u) { dirty = 0u; lit = 0u; }
    barrier();
    if (i<7u) {
        ivec3 p = tileBase;
        if (i != 0u) p[(i-1u)>>1u] += (i&1u) == 1u ? -8 : 8;
        if (worldContains(p)) {
            int t = receiverTile(p);
            if (lampDirty[t] != 0u) atomicOr(dirty, 1u);
            if (lights[t*TILE_WORDS] != 0u) atomicOr(lit, 1u);
        }
    }
    barrier();
    if (dirty == 0u) return;
    ivec3 sub = ivec3(gl_LocalInvocationID.x, 0, gl_LocalInvocationID.y);
    ivec3 base = tileBase+2*ivec3(sub.x&3, (sub.x>>2)+(sub.z>>2)*2, sub.z&3);
    uint open = 0u;
    for (int i = 0; i<8; i++) {
        uint k = worldKind(worldLoad(base+cornerOffset(i)));
        if (k != KV_SOLID && k != KV_UNKNOWN && k != KV_GLASS) open |= 1u<<i;
    }
    vec3 total = vec3(0.0), first = vec3(0.0);
    if (open != 0u && lit != 0u) {
        for (int face = 0; face<6; face++) {
            int axis = face>>1;
            ivec3 dir = ivec3(0);
            dir[axis] = (face&1)*2-1;
            vec3 radiance = vec3(0.0);
            for (int j = 0; j<4; j++) {
                ivec3 d = ivec3(0);
                d[axis] = face&1;
                d[(axis+1)%3] = j&1;
                d[(axis+2)%3] = j>>1;
                // If the face itself lies in a wall, start one step back.
                // Do not drop the wall's reflected light or sample its far side.
                if (!openCorner(open, d)) d -= dir;
                if (openCorner(open, d)) radiance += gatherLamp(base+d, dir);
            }
            total += radiance;
            first += vec3(dir)*luminance(radiance);
        }
    }
    uvec2 result = packDirect(vec3(0.0), total/24.0, first/24.0);
    result.x |= open;
    lampData[bounceIndex(base)] = result;
}
