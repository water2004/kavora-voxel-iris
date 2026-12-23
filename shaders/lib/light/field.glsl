#ifndef KV_FIELD
#define KV_FIELD
#include "/lib/light/scene.glsl"
#include "/lib/light/regional.glsl"
uniform int heldBlockLightValue, heldBlockLightValue2, heldItemId, heldItemId2;
// Inventory contents persist in spectator mode even though the hands and
// the player have left the scene. Gate every light consumer at the source.
uniform bool isSpectator;
bool has_moving_lights() {
    if (isSpectator || KV_HELD <= 0.0) return false;
    return opticalLevel(heldItemId, float(heldBlockLightValue)) > 0.0
        || opticalLevel(heldItemId2, float(heldBlockLightValue2)) > 0.0;
}
// Three contiguous planes of uvec2 pairs. Draft probes scroll in world
// space. Filtered probes and direct light are indexed relative to the eye.
const ivec3 gridSize = ivec3(64, 40, 64);
const int probeCount = gridSize.x*gridSize.y*gridSize.z;
const int draftBase = 3*probeCount;
const int directBase = draftBase+3*probeCount;
layout(std430, binding = KV_BIND_LIGHT_GRID) buffer LightGrid { uvec2 probeData[]; };
uvec2 filteredLobe(int i) { return probeData[i]; }
uvec2 draftLobe(int i) { return probeData[draftBase+i]; }
uvec2 directProbe(int i) { return probeData[directBase+i]; }
ivec3 gridBase() { return ivec3(floor(eyePoint()))-gridSize/2; }
int gridIndex(ivec3 q) { return q.x + 64*(q.z + 64*q.y); }
int draftIndex(ivec3 cell) {
    ivec3 p = cell+cellOrigin().xyz;
    return gridIndex(ivec3(p.x&63, int((uint(p.y)^0x80000000u)%40u), p.z&63));
}
#ifdef KV_GRID_COMPUTE
ivec3 gridInvocation() {
    return ivec3(gl_GlobalInvocationID.x, gl_GlobalInvocationID.y/64u, gl_GlobalInvocationID.y%64u);
}
#endif
bool inGrid(ivec3 q) { return all(lessThan(uvec3(q), uvec3(gridSize))); }


const int DETAIL_LIMIT = 8;
const int TILE_WORDS = DETAIL_LIMIT+2;
layout(std430, binding = KV_BIND_LAMP_CACHE) buffer LampCache {
    uint lights[2048*TILE_WORDS];
    uint lampDirty[2048];
    uvec2 lampData[];
};
// Full incident field, complementary field for receivers resolving nearby
// sources themselves, then one diffuse probe per 2x2x2 group of cells.
const int distantBase = cellCount;
const int bounceBase = distantBase+cellCount;
uvec2 distantLight(int i) { return lampData[distantBase+i]; }


int brickIndex(ivec3 p) {ivec3 b = p>>2; return b.x+32*(b.z+32*b.y); }
int worldTakeBit(inout uvec2 mask) {
    int halfIndex = mask.x == 0u?1:0;
    int k = 32*halfIndex+findLSB(mask[halfIndex]);
    mask[halfIndex] &= mask[halfIndex]-1u;
    return k;
}
ivec3 worldTakePoint(inout uvec2 mask, ivec3 p) {return (p&~3)+worldOffset4(worldTakeBit(mask)); }
uvec2 worldPointMask(ivec3 p) {return worldContains(p)?pointSources[brickIndex(p)]:uvec2(0); }
ivec3 worldSlot(ivec3 p) {return (p+cellOrigin())&(extent-1); }
int lampIndex(ivec3 p) {
    ivec3 t = worldSlot(p);
    return t.x+128*(t.z+128*t.y);
}
uvec2 lampAt(ivec3 p) {
    if (any(greaterThanEqual(uvec3(p), uvec3(extent)))) return uvec2(0);
    return lampData[lampIndex(p)];
}
int receiverTile(ivec3 p) {
    ivec3 t = worldSlot(p)>>3;
    return t.x+16*(t.z+16*t.y);
}
int lightTile(vec3 p) {
    return TILE_WORDS*receiverTile(clamp(ivec3(floor(p)), ivec3(0), extent-1));
}
ivec3 emitterCell(int tile, int i) {
    uint encoded = lights[tile+2+i];
    ivec3 slotPos = ivec3((uvec3(encoded)>>uvec3(0, 14, 7))&uvec3(127, 63, 127));
    return (slotPos-cellOrigin().xyz)&(extent-1);
}
float emitterRadius(uint type) { return type == 2u ? 0.46 : type == 7u ? 0.083 : 0.16; }

float probeCoverage(vec3 delta) {
    return (1.0-smoothstep(23.0, 31.0, length(delta.xz)))*(1.0-smoothstep(12.0, 19.0, abs(delta.y)));
}
float gridCoverage(ivec3 q) {
    return probeCoverage(vec3(q-gridSize/2)+0.5-fract(eyePoint()));
}
uint packEnergy(vec3 x) { return packUnorm4x8(vec4(sqrt(max(vec3(0.0), x))*0.5, 0.0)); }
vec3 energy(uint word) {
    vec3 x = unpackUnorm4x8(word).rgb;
    return x*x*4.0;
}

uvec2 packDirect(vec3 trans, vec3 local, vec3 first) {
    vec3 m = clamp(first/max(1e-6, luminance(local)), vec3(-1.0), vec3(1.0));
    uvec3 s = uvec3(ivec3(round(m*15.0)))&31u;
    uint code = s.x|(s.y<<5u)|(s.z<<10u);
    return uvec2(packUnorm4x8(vec4(trans, 0.0))|(code<<24u),
                 packEnergy(local)|((code>>8u)<<24u));
}

vec3 lampMoment(uvec2 probe) {
    int code = int((probe.x>>24u)|((probe.y>>24u)<<8u));
    return vec3(bitfieldExtract(code, 0, 5), bitfieldExtract(code, 5, 5), bitfieldExtract(code, 10, 5))/15.0;
}

// The grid stores the mean over 4 pi. Reconstruct the cosine response
// as a blend between isotropic illumination and one dominant direction.
// This preserves unit mean over all normals, including opposed emitters.
vec3 cosineResponse(uvec2 entry, vec3 n) {
    if ((entry.y&0xffffffu) == 0u) return vec3(0.0);
    vec3 moment = lampMoment(entry);
    float gain = 1.0-min(length(moment), 1.0)+4.0*max(0.0, dot(moment, n))/max(1.0, length(moment));
    return energy(entry.y)*gain;
}

vec3 lampIrradiance(ivec3 cell, vec3 n) {
    vec3 local = cosineResponse(lampAt(cell), n);
    ivec3 q = cell-gridBase();
    if (!has_moving_lights() || !inGrid(q)) return local;
    return mix(local, cosineResponse(directProbe(gridIndex(q)), n), gridCoverage(q));
}
vec3 lampEstimate(ivec3 cell) {
    uvec2 entry = lampAt(cell);
    ivec3 q = cell-gridBase();
    if (!has_moving_lights() || !inGrid(q)) return energy(entry.y);
    return mix(energy(entry.y), energy(directProbe(gridIndex(q)).y), gridCoverage(q));
}
// Low eight bits in x identify connected receiver samples on each face.
ivec3 cornerOffset(int i) { return ivec3(i&1, (i>>2)&1, (i>>1)&1); }
bool openCorner(uint mask, ivec3 d) {
    return (mask&(1u<<(d.x+2*d.z+4*d.y))) != 0u;
}
int bounceIndex(ivec3 cell) {
    ivec3 q = worldSlot(cell)>>1;
    return bounceBase+q.x+64*(q.z+64*q.y);
}
vec3 diffuseResponse(uvec2 entry, vec3 kernel) {
    return energy(entry.y)*max(0.0, 1.0+dot(lampMoment(entry), kernel));
}
// Face stencil rather than diagonal taps through corners. Each adjacent
// octant must also be open at the exact position where the stencil crosses.
vec3 outerIrradiance(ivec3 cell, vec3 kernel) {
    if (!worldContains(cell)) return vec3(0.0);
    ivec3 sub = cell&1;
    uvec2 center = lampData[bounceIndex(cell)];
    if (!openCorner(center.x, sub)) return vec3(0.0);
    float weight = 3.0;
    vec3 sum = weight*diffuseResponse(center, kernel);
    for (int axis = 0; axis<3; axis++) {
        ivec3 other = cell;
        other[axis] += 2*sub[axis]-1;
        if (!worldContains(other)) continue;
        uvec2 adjacent = lampData[bounceIndex(other)];
        if (!openCorner(adjacent.x, other&1)) continue;
        weight += 1.0;
        sum += diffuseResponse(adjacent, kernel);
    }
    return sum/weight;
}

uniform ivec3 previousCameraPositionInt;
vec3 viewDeltaCells() {return cameraPosition-previousCameraPosition; }
bool windowMoved() {return ((previousCameraPositionInt+4)&~7) != ((cameraPositionInt+4)&~7); }
#endif
