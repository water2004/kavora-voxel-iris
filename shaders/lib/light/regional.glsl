#ifndef KV_REGIONAL_LIGHTS
#define KV_REGIONAL_LIGHTS
#include "/lib/core/cell.glsl"
// One directory shared by shadow capture, visible terrain and the receivers.
// Each 16 m section names 64 bricks. Vertex duplicates are idempotent.
// The two masks count occupied cells, never vertices or fragments.
const ivec3 sections = ivec3(32, 16, 32);
const int sectionCount = 32*16*32;
struct LampBrick {
    uint representative;
    uint low;
    uint high;
};
// Sprite rectangles are stable for the lifetime of an atlas. Resolve
// collisions by comparing both words, including cropped model faces.
const uint maskCount = 4096u;
layout(std430, binding = KV_BIND_BRICK_INDEX) buffer BrickIndex {
    uvec2 pointSources[16384];
    uint changes[16384];
    uvec2 activeBricks[sectionCount];
    uvec2 extraBricks[sectionCount];
    uvec4 spriteMasks[maskCount]; // centre, extent, inspected, mean emissive mask
    uint directory[];
};
// The fixed header describes bricks. Large tables live in a runtime-sized
// tail: declaring millions of individual elements is expensive at GL link
// time even for programs that only read the change mask. Units are uints.
const uint tagCount = 1u<<18u;
const uint spriteCount = 1u<<16u;
const uint spriteBase = tagCount;
const uint faceBase = spriteBase+2u*spriteCount;
const uint previousBase = faceBase+6u*uint(cellCount);
const uint regionalBase = previousBase+2u*uint(cellCount);
uint tagSlot(uint hash) {return hash&(tagCount-1u); }
uint spriteSlot(uint id) {return spriteBase+2u*id; }
uvec2 directoryPair(uint i) {return uvec2(directory[i], directory[i+1u]); }
uint regionalSlot(int k) {return regionalBase+3u*uint(k); }
uint maskSlot(uvec2 rect) {
    uint h = rect.x*2654435769u ^ rect.y*2246822519u;
    return (h^(h>>16u))&(maskCount-1u);
}
float spriteMaskFill(uvec2 rect) {
    uint first = maskSlot(rect);
    for (uint i = 0u; i<8u; i++) {
        uvec4 entry = spriteMasks[(first+i)&(maskCount-1u)];
        if (entry.x == 0u) break;
        if (entry.xy == rect) return uintBitsToFloat(entry.w);
    }
    return 0.0;
}
float opticalLevel(int id, float game) {
    return defaultMask(id)>0.0 ? maskLevel(id) : nativeLevel(id, game);
}
// The same unmodified atlas rectangle can be shared by many blocks.
// A reference also carries that face's tint and its tangent frame.
uint faceSlot(ivec3 c, vec3 n) {
    vec3 a = abs(n);
    int axis = a.y>max(a.x, a.z)?1:a.x>a.z?0:2;
    return faceBase+uint(c.x+extent.x*(c.z+extent.z*c.y)+cellCount*(axis*2+int(n[axis]>0.0)));
}
LampBrick loadLampBrick(int k) {
    uint i = regionalSlot(k);
    return LampBrick(directory[i], directory[i+1u], directory[i+2u]);
}
ivec3 sectionOrigin() {return (cameraPositionInt>>4)-sections/2; }
int sectionIndex(ivec3 s) {return s.x+sections.x*(s.z+sections.z*s.y); }
int offsetIndex(ivec3 q) {return q.x+4*q.z+16*q.y; }
ivec3 worldOffset4(int k) {return ivec3(k&3, k>>4, (k>>2)&3); }
// An invertible permutation gives an 18-bit slot and an 8-bit tag.
// Retain each source's full level and class. Collisions use the local brick.
uint lampHash(uint addr) {return (addr*2654435769u)&0x3ffffffu; }
uint lampTag(int k, int index) {return uint(k*64+index); }
#ifdef KV_RECORD_LAMPS
float requestMask(vec2 mid, vec2 uv) {
    uvec2 rect = uvec2(packUnorm2x16(mid), packUnorm2x16(2.0*abs(mid-uv)));
    if (any(equal(rect, uvec2(0u)))) return 0.0;
    uint first = maskSlot(rect);
    for (uint i = 0u; i<8u; i++) {
        uint slot = (first+i)&(maskCount-1u);
        uvec4 entry = spriteMasks[slot];
        if (entry.xy == rect) return uintBitsToFloat(entry.w);
        if (entry.x != 0u && entry.x != rect.x) continue;
        uint x = atomicCompSwap(spriteMasks[slot].x, 0u, rect.x);
        if (x != 0u && x != rect.x) continue;
        uint y = atomicCompSwap(spriteMasks[slot].y, 0u, rect.y);
        if (y == 0u || y == rect.y) return 0.0;
    }
    return 0.0;
}
// Sample inside the face, at a level no coarser than its shorter side.
// Only unmapped emitters need atlas colour in the regional directory.
vec3 lampPaint(sampler2D atlas, vec2 mid, vec2 uv, vec3 tint) {
    vec2 span = 2.0*abs(mid-uv)*textureSize(atlas, 0);
    float lod = clamp(floor(log2(max(1.0, min(span.x, span.y))))-1.0, 0.0, float(textureQueryLevels(atlas)-1));
    vec2 d = 0.5*abs(mid-uv);
    vec4 sum = vec4(0.0);
    for (int i = 0; i<4; i++) {
        vec4 c = textureLod(atlas, mid+d*(2.0*vec2(i&1, i>>1)-1.0), lod);
        sum += vec4(c.rgb, 1.0)*c.a;
    }
    return sum.rgb/max(sum.a, 1e-5)*tint;
}
void recordLamp(ivec3 block, int id, uint level, vec3 paint) {
    if (level == 0u) return;
    ivec3 s = (block>>4)-sectionOrigin();
    if (!resident(s, sections)) return;
    int page = sectionIndex(s);
    int b = offsetIndex((block>>2)&3);
    atomicOr(activeBricks[page][b>>5], 1u<<(b&31));
    if (defaultMask(id)>0.0) atomicOr(extraBricks[page][b>>5], 1u<<(b&31));
    int k = page*64+b;
    uint slot = regionalSlot(k);
    int index = offsetIndex(block&3);
    if (index<32) atomicOr(directory[slot+1u], 1u<<index);
    else atomicOr(directory[slot+2u], 1u<<(index-32));
    uint hash = lampHash(lampTag(k, index));
    // Four level bits, eight class bits, RGB444. The low byte of the
    // directory entry remains the collision tag.
    uvec3 c = uvec3(round(clamp(paint, 0.0, 1.0)*15.0));
    uint energyCode = (level<<20u)|(uint(id&255)<<12u)|(c.r<<8u)|(c.g<<4u)|c.b;
    atomicMax(directory[slot], energyCode);
    atomicMax(directory[tagSlot(hash)], (energyCode<<8u)|(hash>>18u));
}
#endif
#endif
