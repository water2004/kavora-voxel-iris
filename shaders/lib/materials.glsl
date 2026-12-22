#ifndef KV_MATERIALS
#define KV_MATERIALS

// Block and entity class IDs matching shaders/block.properties.
const int MAT_NONE    = 0;
const int MAT_LEAVES  = 2;
const int MAT_GLASS   = 4;
const int MAT_STAINED = 5;
const int MAT_ICE     = 6;
const int MAT_FOLIAGE = 10;
const int MAT_WATER   = 14;
const int MAT_LAVA    = 15;
const int MAT_ENTITY  = 16;
const int MAT_HAND    = 32;

bool isFoliage(int id) { return id == MAT_LEAVES || id == MAT_FOLIAGE; }
bool isGlassBlock(int id) { return id == MAT_GLASS || id == MAT_STAINED || id == MAT_ICE; }

#endif
