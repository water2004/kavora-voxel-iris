#ifndef KV_FIELD
#define KV_FIELD
#include "/lib/core/storage.glsl"
#include "/lib/world/scene.glsl"
#include "/lib/world/directory.glsl"
uniform int heldBlockLightValue, heldBlockLightValue2, heldItemId, heldItemId2;
// Inventory contents persist in spectator mode even though the hands and
// the player have left the scene. Gate every light consumer at the source.
uniform bool isSpectator;
float held_light_level(int hand) {
    if (isSpectator || KV_HELD <= 0.0) return 0.0;
    int id = hand == 0 ? heldItemId : heldItemId2;
    int vanilla_level = hand == 0 ? heldBlockLightValue : heldBlockLightValue2;
    return opticalLevel(id, float(vanilla_level)) / 15.0;
}

bool has_moving_lights() {
    return held_light_level(0) > 0.0 || held_light_level(1) > 0.0;
}

// Three contiguous planes of uvec2 pairs. Draft probes scroll in world
// space. Filtered probes and direct light are indexed relative to the eye.
const ivec3 gridSize = ivec3(64, 40, 64);
const int probeCount = gridSize.x * gridSize.y * gridSize.z;
const int draftBase = 3 * probeCount;
const int directBase = draftBase + 3 * probeCount;
layout(std430, binding = KV_BIND_LIGHT_GRID) buffer LightGrid {
    uvec2 probeData[];
};
uvec2 filteredLobe(int index) {
    return probeData[index];
}

uvec2 draftLobe(int index) {
    return probeData[draftBase + index];
}

uvec2 directProbe(int index) {
    return probeData[directBase + index];
}

ivec3 gridBase() {
    return ivec3(floor(eyePoint())) - gridSize / 2;
}

int gridIndex(ivec3 probe_cell) {
    return flatten(probe_cell.xzy, gridSize.xz);
}

int draftIndex(ivec3 cell) {
    ivec3 world_cell = cell + cellOrigin().xyz;
    // Shift signed world heights into an unsigned interval before wrapping across Y = 0.
    int wrapped_height = int((uint(world_cell.y) ^ 0x80000000u) % uint(gridSize.y));
    return gridIndex(ivec3(world_cell.x & (gridSize.x - 1), wrapped_height, world_cell.z & (gridSize.z - 1)));
}
#ifdef KV_GRID_COMPUTE
ivec3 gridInvocation() {
    return ivec3(gl_GlobalInvocationID.x, gl_GlobalInvocationID.y / uint(gridSize.z),
                 gl_GlobalInvocationID.y % uint(gridSize.z));
}
#endif
bool inGrid(ivec3 probe_cell) {
    return all(lessThan(uvec3(probe_cell), uvec3(gridSize)));
}

const int DETAIL_LIMIT = 8;
const int TILE_WORDS = DETAIL_LIMIT + 2;
layout(std430, binding = KV_BIND_LAMP_CACHE) buffer LampCache {
    uint lights[2048 * TILE_WORDS];
    uint lampDirty[2048];
    uvec2 lampData[];
};
// Full incident field, complementary field for receivers resolving nearby
// sources themselves, then one diffuse probe per 2x2x2 group of cells.
const int distantBase = cellCount;
const int bounceBase = distantBase + cellCount;
uvec2 distantLight(int index) {
    return lampData[distantBase + index];
}

int brickIndex(ivec3 cell) {
    ivec3 brick = cell >> 2;
    return brick.x + 32 * (brick.z + 32 * brick.y);
}

int worldTakeBit(inout uvec2 mask) {
    int halfIndex = mask.x == 0u ? 1 : 0;
    int bit_index = 32 * halfIndex + findLSB(mask[halfIndex]);
    mask[halfIndex] &= mask[halfIndex] - 1u;
    return bit_index;
}

ivec3 worldTakePoint(inout uvec2 mask, ivec3 cell) {
    return (cell & ~3) + worldOffset4(worldTakeBit(mask));
}

uvec2 worldPointMask(ivec3 cell) {
    return worldContains(cell) ? pointSources[brickIndex(cell)] : uvec2(0);
}

ivec3 worldSlot(ivec3 cell) {
    return (cell + cellOrigin()) & (extent - 1);
}

int lampIndex(ivec3 cell) {
    ivec3 slot = worldSlot(cell);
    return flatten(slot.xzy, extent.xz);
}

uvec2 lampAt(ivec3 cell) {
    if (any(greaterThanEqual(uvec3(cell), uvec3(extent)))) return uvec2(0);
    return lampData[lampIndex(cell)];
}

int receiverTile(ivec3 cell) {
    ivec3 tile = worldSlot(cell) >> 3;
    return tile.x + 16 * (tile.z + 16 * tile.y);
}

int lightTile(vec3 receiver_position) {
    return TILE_WORDS * receiverTile(clamp(ivec3(floor(receiver_position)), ivec3(0), extent - 1));
}

ivec3 emitterCell(int tile, int source_index) {
    uint encoded = lights[tile + 2 + source_index];
    int linear_slot = int(encoded);
    ivec3 slot =
        ivec3(linear_slot % extent.x, linear_slot / (extent.x * extent.z), (linear_slot / extent.x) % extent.z);
    return (slot - cellOrigin()) & (extent - 1);
}

float emitterRadius(uint type) {
    return type == KV_SOLID ? 0.46 : type == KV_THIN ? 0.083 : 0.16;
}

float probeCoverage(vec3 delta) {
    return (1.0 - smoothstep(23.0, 31.0, length(delta.xz))) * (1.0 - smoothstep(12.0, 19.0, abs(delta.y)));
}

float gridCoverage(ivec3 probe_cell) {
    return probeCoverage(vec3(probe_cell - gridSize / 2) + 0.5 - fract(eyePoint()));
}

uint packEnergy(vec3 radiance) {
    return packUnorm4x8(vec4(sqrt(max(vec3(0.0), radiance)) * 0.5, 0.0));
}

vec3 energy(uint word) {
    vec3 encoded_energy = unpackUnorm4x8(word).rgb;
    return encoded_energy * encoded_energy * 4.0;
}

// The two RGB payloads leave two spare bytes for three signed 5-bit components.
uvec2 packDirect(vec3 transmittance, vec3 local, vec3 first_moment) {
    vec3 normalized_moment = clamp(first_moment / max(1e-6, luminance(local)), vec3(-1.0), vec3(1.0));
    uvec3 signed_components = uvec3(ivec3(round(normalized_moment * 15.0))) & 31u;
    uint code = signed_components.x | (signed_components.y << 5u) | (signed_components.z << 10u);
    return uvec2(packUnorm4x8(vec4(transmittance, 0.0)) | (code << 24u), packEnergy(local) | ((code >> 8u) << 24u));
}

vec3 lampMoment(uvec2 probe) {
    int code = int((probe.x >> 24u) | ((probe.y >> 24u) << 8u));
    return vec3(bitfieldExtract(code, 0, 5), bitfieldExtract(code, 5, 5), bitfieldExtract(code, 10, 5)) / 15.0;
}

// The grid stores the mean over 4 pi. Reconstruct the cosine response
// as a blend between isotropic illumination and one dominant direction.
// This preserves unit mean over all normals, including opposed emitters.
vec3 cosineResponse(uvec2 entry, vec3 surface_normal) {
    if ((entry.y & 0xffffffu) == 0u) return vec3(0.0);
    vec3 moment = lampMoment(entry);
    float gain =
        1.0 - min(length(moment), 1.0) + 4.0 * max(0.0, dot(moment, surface_normal)) / max(1.0, length(moment));
    return energy(entry.y) * gain;
}

vec3 lampIrradiance(ivec3 cell, vec3 surface_normal) {
    vec3 local = cosineResponse(lampAt(cell), surface_normal);
    ivec3 probe_cell = cell - gridBase();
    if (!has_moving_lights() || !inGrid(probe_cell)) return local;
    return mix(local, cosineResponse(directProbe(gridIndex(probe_cell)), surface_normal), gridCoverage(probe_cell));
}

vec3 lampEstimate(ivec3 cell) {
    uvec2 entry = lampAt(cell);
    ivec3 probe_cell = cell - gridBase();
    if (!has_moving_lights() || !inGrid(probe_cell)) return energy(entry.y);
    return mix(energy(entry.y), energy(directProbe(gridIndex(probe_cell)).y), gridCoverage(probe_cell));
}

// Low eight bits in x identify connected receiver samples on each face.
ivec3 cornerOffset(int corner_index) {
    return ivec3(corner_index & 1, (corner_index >> 2) & 1, (corner_index >> 1) & 1);
}

bool openCorner(uint mask, ivec3 offset) {
    return (mask & (1u << (offset.x + 2 * offset.z + 4 * offset.y))) != 0u;
}

int bounceIndex(ivec3 cell) {
    ivec3 bounce_cell = worldSlot(cell) >> 1;
    return bounceBase + flatten(bounce_cell.xzy, extent.xz / 2);
}

vec3 diffuseResponse(uvec2 entry, vec3 kernel) {
    return energy(entry.y) * max(0.0, 1.0 + dot(lampMoment(entry), kernel));
}

// Face stencil rather than diagonal taps through corners. Each adjacent
// octant must also be open at the exact position where the stencil crosses.
vec3 outerIrradiance(ivec3 cell, vec3 kernel) {
    if (!worldContains(cell)) return vec3(0.0);
    ivec3 octant = cell & 1;
    uvec2 center = lampData[bounceIndex(cell)];
    if (!openCorner(center.x, octant)) return vec3(0.0);
    float weight = 3.0;
    vec3 sum = weight * diffuseResponse(center, kernel);
    for (int axis = 0; axis < 3; axis++) {
        ivec3 other = cell;
        other[axis] += 2 * octant[axis] - 1;
        if (!worldContains(other)) continue;
        uvec2 adjacent = lampData[bounceIndex(other)];
        if (!openCorner(adjacent.x, other & 1)) continue;
        weight += 1.0;
        sum += diffuseResponse(adjacent, kernel);
    }
    return sum / weight;
}

uniform ivec3 previousCameraPositionInt;
vec3 viewDeltaCells() {
    return cameraPosition - previousCameraPosition;
}

bool windowMoved() {
    return cell_origin_at(previousCameraPositionInt) != cellOrigin();
}
#endif
