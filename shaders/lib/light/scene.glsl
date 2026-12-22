#ifndef KV_OPTICAL_SCENE
#define KV_OPTICAL_SCENE
#include "/lib/core/cell.glsl"
#include "/lib/sky/climate.glsl"
uniform usampler3D voxelScene, voxelBounds;
#define eye eyePoint()
#define viewOrigin cellOrigin()
const uint KV_UNKNOWN = 0u, KV_AIR = 1u, KV_SOLID = 2u, KV_WATER = 3u,
           KV_LEAVES = 4u, KV_GLASS = 5u, KV_PARTIAL = 6u, KV_THIN = 7u;
bool worldContains(ivec3 p) {return resident(p, extent); }
uvec2 worldLoad(ivec3 p) {
    if (!worldContains(p)) return uvec2(0u, 0xffffffffu);
    return uvec2(texelFetch(voxelScene, p, 0).r, texelFetch(voxelBounds, p, 0).r);
}
uvec3 modelAxes(uvec2 v) {return (uvec3(v.y)>>uvec3(0, 9, 18))&511u; }
uint worldKind(uvec2 v) {
    if (v.x == 0u) return v.y == 0xffffffffu?KV_UNKNOWN:KV_AIR;
    int id = cellId(v.x);
    if (id == MAT_WATER) return KV_WATER;
    if (id == MAT_LEAVES) return KV_LEAVES;
    if (isGlassBlock(id)) return KV_GLASS;
    if (id == MAT_FOLIAGE || coral(id)) return KV_THIN;
    uvec3 axes = modelAxes(v);
    ivec3 span = findMSB(axes)-findLSB(axes);
    if (all(greaterThan(axes, uvec3(0u)))) {
        if (any(equal(span, ivec3(0))) && int(span.x<8)+int(span.y<8)+int(span.z<8) >= 2) return KV_THIN;
        if (all(greaterThan(span, ivec3(0))) && any(lessThan(span, ivec3(8))))
            return v.x>>28u != 0u && max(span.x, span.z) <= 3?KV_THIN:KV_PARTIAL;
    }
    return KV_SOLID;
}
float worldEmission(uvec2 v) {return cellGlow(v.x); }
vec3 worldTint(uvec2 v) {
    int id = cellId(v.x);
    return useSpriteColour(id) ? spriteTint(cellColor(v.x)) : lampFlux(id);
}
vec3 worldAlbedo(uvec2 v) {return cellColor(v.x); }
float skyAccess(uvec2 v) {
#ifdef KV_END
    return 1.0;
#elif defined(KV_NETHER)
    return 0.0;
#else
    if (v.x == 0u) return 1.0;
    return float(max(0, findMSB(v.y>>27u)))*0.25;
#endif
}
bool shapeHit(uvec2 v, vec3 o, vec3 inv, float enter, float leave, out vec3 n, out float t) {
    uvec3 m = modelAxes(v);
    vec3 a = (vec3(findLSB(m))*0.125-o)*inv;
    vec3 b = (vec3(findMSB(m))*0.125-o)*inv;
    vec3 low = min(a, b), high = max(a, b);
    t = max(low.x, max(low.y, low.z));
    n = -sign(inv)*vec3(equal(low, vec3(t)));
    return min(leave, min(high.x, min(high.y, high.z)))>max(enter, t);
}
bool shapeHit(uvec2 v, vec3 o, vec3 inv, float enter, float leave, out vec3 n) {
    float t;
    return shapeHit(v, o, inv, enter, leave, n, t);
}
float probeOpening(uvec2 v, int face) {
    if (worldKind(v) != KV_PARTIAL) return 1.0;
    uvec3 m = modelAxes(v);
    vec3 span = vec3(findMSB(m)-findLSB(m))*0.125;
    int axis = face>>1;
    return 1.0-span[(axis+1)%3]*span[(axis+2)%3];
}
vec3 glassTransmission(uvec2 v) {return transmission(v.x); }
// Transmission on a finite interval ending in a source. Only the
// emitter itself is excluded. A wall in the preceding cell is tested.
vec3 lampSegment(vec3 p, vec3 delta, ivec3 target) {
    ivec3 c = ivec3(floor(p)), stepDir = ivec3(sign(delta));
    vec3 inv = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(delta, vec3(0.0)))/max(abs(delta), vec3(0.000001));
    vec3 stride = abs(inv);
    vec3 next = (vec3(c+max(stepDir, ivec3(0)))-p)*inv;
    vec3 tr = vec3(1.0);
    float a = 0.0;
    for (int i = 0; i<27 && c != target; i++) {
        float b = min(1.0, min(next.x, min(next.y, next.z)));
        uvec2 v = worldLoad(c);
        uint kind = worldKind(v);
        if (kind == KV_SOLID) return vec3(0.0);
        if (kind == KV_PARTIAL) {
            vec3 n;
            if (shapeHit(v, p-vec3(c), inv, a, b, n)) return vec3(0.0);
        } else if (kind == KV_WATER) tr *= exp(-waterAttenuation(viewerClimate())*((b-a)*length(delta)));
        else if (kind == KV_GLASS || kind == KV_LEAVES) tr *= transmission(v.x);
        if (b >= 1.0) break;
        ivec3 stepMask = ivec3(lessThanEqual(next, vec3(b)));
        c += stepMask*stepDir;
        next += vec3(stepMask)*stride;
        a = b;
    }
    return tr;
}
#endif
