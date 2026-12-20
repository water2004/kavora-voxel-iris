#ifndef KV_REGIONAL_LIGHTS
#define KV_REGIONAL_LIGHTS
#include "/lib/cell.glsl"
// One directory shared by shadow capture, visible terrain and the receivers.
// Each 16 m section names 64 bricks. Vertex duplicates are idempotent.
// The two masks count occupied cells, never vertices or fragments.
const ivec3 sections=ivec3(32,16,32);
const int sectionCount=32*16*32;
struct LampBrick {
    uint representative;
    uint low;
    uint high;
};
layout(std430,binding=9) buffer BrickIndex {
    uvec2 pointSources[16384];
    uvec2 previousCells[1048576];
    uint changes[16384];
    uvec2 activeBricks[sectionCount];
    uvec2 extraBricks[sectionCount];
    uvec4 spriteMasks[maskCount]; // pending centre, extent, checked centre, authored
    uint lampTags[262144];
    uvec2 spriteRect[65536];
    uint faceRefs[6*1048576];
    uint regional[];
};
float emissionMask(int id){
    float mask=defaultMask(id);
    if(mask>0. && spriteMasks[id-firstMask].w!=0u) return 0.;
    return mask;
}
float opticalLevel(int id,float game){
    return emissionMask(id)>0. ? maskLevel(id) : nativeLevel(id,game);
}
// The same unmodified atlas rectangle can be shared by many blocks.
// A reference also carries that face's tint and its tangent frame.
int faceSlot(ivec3 c,vec3 n){
    vec3 a=abs(n);
    int axis=a.y>max(a.x,a.z)?1:a.x>a.z?0:2;
    return c.x+128*(c.z+128*c.y)+1048576*(axis*2+int(n[axis]>0.));
}
LampBrick loadLampBrick(int k){return LampBrick(regional[3*k],regional[3*k+1],regional[3*k+2]);}
ivec3 sectionOrigin(){return (cameraPositionInt>>4)-sections/2;}
int sectionIndex(ivec3 s){return s.x+sections.x*(s.z+sections.z*s.y);}
int offsetIndex(ivec3 q){return q.x+4*q.z+16*q.y;}
ivec3 worldOffset4(int k){return ivec3(k&3,k>>4,(k>>2)&3);}
// An invertible permutation gives an 18-bit slot and an 8-bit tag.
// Retain each source's full level and class. Collisions use the local brick.
uint lampHash(uint addr){return (addr*2654435769u)&0x3ffffffu;}
uint lampTag(int k,int index){return uint(k*64+index);}
#ifdef KV_RECORD_LAMPS
void requestMask(int id,vec2 mid,vec2 uv){
    if(defaultMask(id)<=0. || any(greaterThanEqual(uv,mid))) return;
    int slot=id-firstMask;
    uint center=packUnorm2x16(mid);
    if(spriteMasks[slot].z==center) return;
    atomicExchange(spriteMasks[slot].x,center);
    atomicExchange(spriteMasks[slot].y,packUnorm2x16(2.*(mid-uv)));
}
void recordLamp(ivec3 block,int id,uint level) {
    if(level==0u) return;
    ivec3 s=(block>>4)-sectionOrigin();
    if(!resident(s,sections)) return;
    int page=sectionIndex(s);
    int b=offsetIndex((block>>2)&3);
    atomicOr(activeBricks[page][b>>5],1u<<(b&31));
    if(emissionMask(id)>0.) atomicOr(extraBricks[page][b>>5],1u<<(b&31));
    int k=page*64+b;
    int index=offsetIndex(block&3);
    if(index<32) atomicOr(regional[3*k+1],1u<<index);
    else atomicOr(regional[3*k+2],1u<<(index-32));
    uint hash=lampHash(lampTag(k,index));
    uint energyCode=(level<<8u)|uint(id&255);
    atomicMax(regional[3*k],energyCode);
    atomicMax(lampTags[hash&0x3ffffu],(energyCode<<8u)|(hash>>18u));
}
#endif
#endif
