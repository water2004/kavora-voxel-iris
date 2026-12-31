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
const int MAT_COLORED_WATER = 9;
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

// Emissive classes follow block.properties. Buds are ordered by size,
// and each fan has the same index within its group as its matching coral.
const int MAT_WARM_LIGHT = 40;
const int MAT_SOUL_LIGHT = 41;
const int MAT_SEA_LANTERN = 42;
const int MAT_REDSTONE_LIGHT = 43;
const int MAT_GLOWSTONE = 44;
const int MAT_PORTAL_LIGHT = 45;
const int MAT_TEAL_LIGHT = 46;
const int MAT_PEARLESCENT_FROGLIGHT = 47;
const int MAT_END_ROD = 48;
const int MAT_SMALL_BUD = 49;
const int MAT_MEDIUM_BUD = 50;
const int MAT_LARGE_BUD = 51;
const int MAT_AMETHYST_CLUSTER = 52;
const int MAT_BRAIN_CORAL = 53;
const int MAT_BUBBLE_CORAL = 54;
const int MAT_FIRE_CORAL = 55;
const int MAT_HORN_CORAL = 56;
const int MAT_TUBE_CORAL = 57;
const int MAT_BRAIN_FAN = 58;
const int MAT_BUBBLE_FAN = 59;
const int MAT_FIRE_FAN = 60;
const int MAT_HORN_FAN = 61;
const int MAT_TUBE_FAN = 62;
const int MAT_VERDANT_FROGLIGHT = 63;

// Occlusion and model layout are separate from the six-bit surface finish.
const int THIN_COVER = 64;
const int ATTACHED_FACES = 128;

// Item light level in bits 8..11, terrain class and shape flags in
// bits 0..7. Iris can report -1 or 65535 for unmapped objects.
const int mapping_mask = 0xfff;

bool has_material_mapping(int mapping) {
    return mapping > 0 && mapping <= mapping_mask;
}

int terrain_class(int mapping) {
    return has_material_mapping(mapping) ? mapping & 255 : MAT_DEFAULT;
}

int block_material(int block_class) {
    return block_class & 63;
}

bool thin_cover(int block_class) {
    return (block_class & (THIN_COVER | ATTACHED_FACES)) != 0;
}

bool attached_faces(int block_class) {
    return (block_class & ATTACHED_FACES) != 0;
}

// The near grid is only a window into the larger regional directory.
// Negative coordinates can still identify a real regional light.
struct LampOwner {
    ivec3 cell;
    bool present;
};

// Both terrain light lists describe discrete emitters. Lava contributes
// through surface hits, and emissive entities have no terrain cell.
bool indexed_lamp(int material_id, bool emits_light) {
    return emits_light && material_id != MAT_LAVA && material_id != MAT_ENTITY;
}

bool is_amethyst_growth(int material_id) {
    return material_id >= MAT_SMALL_BUD && material_id <= MAT_AMETHYST_CLUSTER;
}

bool is_coral(int material_id) {
    return material_id >= MAT_BRAIN_CORAL && material_id <= MAT_TUBE_FAN;
}

bool is_foliage(int id) {
    return id == MAT_LEAVES || id == MAT_FOLIAGE;
}

bool is_water_material(int id) {
    return id == MAT_WATER || id == MAT_COLORED_WATER;
}

bool is_window_glass(int id) {
    return id == MAT_TINTED_GLASS || id == MAT_CLEAR_GLASS;
}

bool is_glass_block(int id) {
    return is_window_glass(id) || id == MAT_ICE;
}

#endif
