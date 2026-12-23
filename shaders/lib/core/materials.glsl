#ifndef KV_MATERIALS
#define KV_MATERIALS

// Block and entity class IDs matching shaders/block.properties.
const int MAT_NONE = 0;
const int MAT_DEFAULT = 1;
const int MAT_LEAVES = 2;
const int MAT_GRASS_BLOCK = 3;
const int MAT_TINTED_GLASS = 4;
const int MAT_CLEAR_GLASS = 5;
const int MAT_ICE = 6;
const int MAT_SNOW = 7;
const int MAT_SAND = 8;
const int MAT_FOLIAGE = 10;
const int MAT_POLISHED_STONE = 11;
const int MAT_IRON = 12;
const int MAT_WOOD = 13;
const int MAT_WATER = 14;
const int MAT_LAVA = 15;
const int MAT_ENTITY = 16;
const int MAT_SOIL = 17;
const int MAT_CLOTH = 18;
const int MAT_BARK = 19;
const int MAT_GOLD = 20;
const int MAT_COPPER = 21;
const int MAT_EXPOSED_COPPER = 22;
const int MAT_PATINA = 23;
const int MAT_CRYSTAL = 24;
const int MAT_GLAZED_TILE = 25;
const int MAT_OBSIDIAN = 26;
const int MAT_BRICK = 27;
const int MAT_CONCRETE = 28;
const int MAT_NETHERITE = 29;
const int MAT_GEL = 30;
const int MAT_SANDSTONE = 31;
const int MAT_HAND = 32;

bool isFoliage(int id) { return id == MAT_LEAVES || id == MAT_FOLIAGE; }
bool isGlassBlock(int id) { return id == MAT_TINTED_GLASS || id == MAT_CLEAR_GLASS || id == MAT_ICE; }

#endif
